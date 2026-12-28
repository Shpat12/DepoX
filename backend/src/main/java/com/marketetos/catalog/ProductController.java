package com.marketetos.catalog;

import com.marketetos.core.*;
import com.marketetos.stock.StockService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.*;
import java.util.stream.Collectors;

@RestController
@RequestMapping("/api")
@Transactional
public class ProductController {
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final StockService stock;

    public ProductController(Db db, Once once, Audit audit, StockService stock) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.stock = stock;
    }

    public record ProductIn(@NotBlank @Size(max = 160) String name, List<@NotBlank @Size(max = 40) String> barcodes, UUID categoryId,
                            @NotBlank @Size(max = 12) String unit, @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal salePrice,
                            @DecimalMin("0") @Digits(integer = 8, fraction = 4) BigDecimal costPrice, @NotNull @DecimalMin("0") @DecimalMax("100") BigDecimal vatRate,
                            @DecimalMin("0") @Digits(integer = 9, fraction = 3) BigDecimal minStock,
                            @Pattern(regexp = "|\\d{1,5}", message = "deri në 5 shifra") String scaleCode, boolean quick,
                            UUID storeId, @DecimalMin("0") @Digits(integer = 9, fraction = 3) BigDecimal initialStock, java.time.Instant updatedAt, UUID id) {
        ProductIn without(List<String> kept) { return new ProductIn(name, kept, categoryId, unit, salePrice, costPrice, vatRate, minStock, scaleCode, quick, storeId, initialStock, updatedAt, id); }
    }
    public record Price(@NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal salePrice) {}
    public record Ids(@NotEmpty @Size(max = 2000) List<@NotNull UUID> ids) {}
    /** fiscalCode: kategoria sipas listës së ATK-së, p.sh. PP për pemë dhe perime. */
    public record Category(@NotBlank @Size(max = 80) String name, @Pattern(regexp = "[A-Z]{2,3}") String fiscalCode) {}

    @Access({Perm.PRODUCTS, Perm.PRICES, Perm.STOCK_VIEW, Perm.STOCK, Perm.SUPPLY, Perm.SELL})
    @GetMapping("/products")
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId) {
        var rows = db.list("""
                select p.id, p.name, p.category_id, c.name as category, p.unit, p.sale_price, p.cost_price, p.vat_rate, p.min_stock, p.scale_code, p.quick, p.price_at, p.updated_at,
                  coalesce((select array_agg(b.barcode order by b.barcode) from product_barcodes b where b.product_id = p.id), '{}') as barcodes,
                  coalesce((select sum(s.qty) from stock s where s.product_id = p.id and s.store_id = any(:stores)), 0) as qty
                from products p left join categories c on c.id = p.category_id where p.active order by p.name""", "stores", Ctx.stores(storeId));
        if (!Ctx.can(Perm.COSTS)) rows.forEach(r -> r.remove("costPrice"));
        return rows;
    }

    @Access(Perm.PRODUCTS)
    @PostMapping("/products")
    public Map<String, Object> create(@Valid @RequestBody ProductIn in) {
        return once.run(() -> {
            ProductIn p = in;
            // I krijuar pa server: ndërkohë barkodin mund ta ketë marrë një produkt tjetër. Produkti ruhet, sepse është shitur ndoshta tashmë.
            if (Once.late().isPresent() && in.barcodes() != null) {
                var taken = new ArrayList<String>();
                for (String c : in.barcodes()) db.find("select p.name from product_barcodes b join products p on p.id = b.product_id where b.barcode = :c", "c", c.trim())
                        .ifPresent(o -> { taken.add(c); audit.log("product.twin", null, in.id(), "«" + in.name() + "» u ruajt pa barkodin " + c.trim() + ", sepse i takon «" + o.str("name") + "»: ndoshta janë i njëjti produkt"); });
                p = in.without(in.barcodes().stream().filter(c -> !taken.contains(c)).toList());
            }
            UUID id = insert(p);
            audit.log("product.create", null, id, "Produkt i ri: " + in.name() + ", " + Money.fmt(in.salePrice()));
            if (in.initialStock() != null && in.initialStock().signum() > 0) {
                Ctx.require(Perm.STOCK);
                stock.move(Ctx.store(in.storeId()), id, "initial", in.initialStock(), in.costPrice(), null, "Stoku fillestar");
            }
            return Map.of("id", id);
        });
    }

    UUID insert(ProductIn in) {
        UUID id = db.one("""
                insert into products (id, name, category_id, unit, sale_price, cost_price, vat_rate, min_stock, scale_code, quick)
                values (coalesce(:id::uuid, gen_random_uuid()), :n, :c, :u, :s, :k, :v, :m, nullif(:sc, ''), :q) returning id""",
                "n", in.name().trim(), "c", in.categoryId(), "u", in.unit(), "s", in.salePrice(), "k", Money.nz(in.costPrice()), "v", in.vatRate(),
                "m", Money.nz(in.minStock()), "sc", in.scaleCode(), "q", in.quick(), "id", in.id()).id("id");
        barcodes(id, in.barcodes());
        return id;
    }

    private void barcodes(UUID id, List<String> codes) {
        db.exec("delete from product_barcodes where product_id = :id", "id", id);
        if (codes == null) return;
        for (String code : codes.stream().map(String::trim).filter(c -> !c.isEmpty()).collect(Collectors.toCollection(LinkedHashSet::new))) {
            db.find("select p.name from product_barcodes b join products p on p.id = b.product_id where b.barcode = :c", "c", code)
                    .ifPresent(p -> { throw ApiException.conflict("Barkodi " + code + " i takon produktit «" + p.str("name") + "»."); });
            db.exec("insert into product_barcodes (barcode, product_id) values (:c, :id)", "c", code, "id", id);
        }
    }

    @Access(Perm.PRODUCTS)
    @PutMapping("/products/{id}")
    public Map<String, Object> update(@PathVariable UUID id, @Valid @RequestBody ProductIn in) {
        var old = db.one("select * from products where id = :id and active for no key update", "id", id);
        // Dikush tjetër e ndryshoi ndërkohë: ruajtja do t'ia kthente çmimin e vjetër pa e ditur askush.
        if (in.updatedAt() != null && !in.updatedAt().equals(old.time("updatedAt"))) throw new ApiException(409, "changed", "Ky produkt u ndryshua ndërkohë nga dikush tjetër. Mbylleni dhe hapeni përsëri.");
        BigDecimal cost = Ctx.can(Perm.COSTS) && in.costPrice() != null ? in.costPrice() : old.num("costPrice");
        priceChange(id, old, in.salePrice());
        db.exec("""
                update products set name = :n, category_id = :c, unit = :u, sale_price = :s, cost_price = :k, vat_rate = :v, min_stock = :m,
                  scale_code = nullif(:sc, ''), quick = :q, updated_at = now() where id = :id""",
                "n", in.name().trim(), "c", in.categoryId(), "u", in.unit(), "s", in.salePrice(), "k", cost, "v", in.vatRate(),
                "m", Money.nz(in.minStock()), "sc", in.scaleCode(), "q", in.quick(), "id", id);
        barcodes(id, in.barcodes());
        if (cost.compareTo(old.num("costPrice")) != 0)
            audit.log("product.cost", null, id, "Çmimi i blerjes i «" + old.str("name") + "»: " + old.num("costPrice").stripTrailingZeros().toPlainString().replace('.', ',') + " → " + cost.stripTrailingZeros().toPlainString().replace('.', ',') + " €");
        audit.log("product.update", null, id, "Ndryshoi produktin «" + in.name() + "»");
        return Map.of("ok", true);
    }

    void priceChange(UUID id, Db.Row old, BigDecimal price) {
        if (price.compareTo(old.num("salePrice")) == 0) return;
        Ctx.require(Perm.PRICES);
        audit.log("product.price", null, id, "Çmimi i «" + old.str("name") + "»: " + Money.fmt(old.num("salePrice")) + " → " + Money.fmt(price));
    }

    @Access(Perm.PRICES)
    @PutMapping("/products/{id}/price")
    public Map<String, Object> price(@PathVariable UUID id, @Valid @RequestBody Price in) {
        var old = db.one("select name, sale_price from products where id = :id and active for no key update", "id", id);
        priceChange(id, old, in.salePrice());
        db.exec("update products set sale_price = :s, updated_at = now() where id = :id", "s", in.salePrice(), "id", id);
        return Map.of("ok", true);
    }

    /** I njëjti ndryshim nga një pajisje pa server. Vlen çmimi që u vendos më vonë, jo ai që arriti më vonë. */
    @Access(Perm.PRICES)
    @PostMapping("/products/{id}/price")
    public Map<String, Object> latePrice(@PathVariable UUID id, @Valid @RequestBody Price in) {
        return once.run(() -> {
            var old = db.one("select name, sale_price, price_at from products where id = :id and active for no key update", "id", id);
            if (Once.late().isPresent() && old.get("priceAt") != null && old.time("priceAt").isAfter(Once.at())) {
                if (in.salePrice().compareTo(old.num("salePrice")) != 0)
                    audit.log("product.price", null, id, "Çmimi i «" + old.str("name") + "» " + Money.fmt(in.salePrice()) + ", i vendosur pa server, nuk u mor: më vonë u vendos " + Money.fmt(old.num("salePrice")));
                return Map.of("ok", true, "kept", true);
            }
            priceChange(id, old, in.salePrice());
            db.exec("update products set sale_price = :s, price_at = :at, updated_at = now() where id = :id", "s", in.salePrice(), "at", Once.at(), "id", id);
            return Map.of("ok", true);
        });
    }

    /** Fshirje e butë: shitjet e kaluara e ruajnë produktin, ndërsa barkodi lirohet. */
    @Access(Perm.PRODUCTS)
    @DeleteMapping("/products/{id}")
    public Map<String, Object> delete(@PathVariable UUID id) {
        var p = db.one("update products set active = false, updated_at = now() where id = :id and active returning name", "id", id);
        db.exec("delete from product_barcodes where product_id = :id", "id", id);
        audit.log("product.delete", null, id, "Fshiu produktin «" + p.str("name") + "»");
        return Map.of("ok", true);
    }

    /** Disa produkte njëherësh: ose të gjitha, ose asnjë. Ato që i ka fshirë dikush ndërkohë nuk e ndalin. */
    @Access(Perm.PRODUCTS)
    @PostMapping("/products/delete")
    public Map<String, Object> deleteMany(@Valid @RequestBody Ids in) {
        UUID[] ids = in.ids().stream().distinct().sorted().toArray(UUID[]::new);
        var gone = db.list("update products set active = false, updated_at = now() where id = any(:i) and active returning id, name", "i", ids);
        db.exec("delete from product_barcodes where product_id = any(:i)", "i", ids);
        gone.forEach(p -> audit.log("product.delete", null, p.id("id"), "Fshiu produktin «" + p.str("name") + "»"));
        return Map.of("deleted", gone.size());
    }

    @Access
    @GetMapping("/categories")
    public List<Db.Row> categories() { return db.list("select id, name, fiscal_code from categories order by name"); }

    @Access(Perm.PRODUCTS)
    @PostMapping("/categories")
    public Map<String, Object> addCategory(@Valid @RequestBody Category in) {
        return Map.of("id", db.one("insert into categories (name, fiscal_code) values (:n, :f) returning id", "n", in.name().trim(), "f", in.fiscalCode()).id("id"));
    }

    @Access(Perm.PRODUCTS)
    @PutMapping("/categories/{id}")
    public Map<String, Object> renameCategory(@PathVariable UUID id, @Valid @RequestBody Category in) {
        db.one("update categories set name = :n, fiscal_code = coalesce(:f, fiscal_code) where id = :id returning id", "n", in.name().trim(), "f", in.fiscalCode(), "id", id);
        return Map.of("ok", true);
    }

    @Access(Perm.PRODUCTS)
    @DeleteMapping("/categories/{id}")
    public Map<String, Object> deleteCategory(@PathVariable UUID id) {
        db.exec("update products set category_id = null where category_id = :id", "id", id);
        if (db.exec("delete from categories where id = :id", "id", id) == 0) throw ApiException.notFound("Kategoria nuk u gjet.");
        return Map.of("ok", true);
    }
}
