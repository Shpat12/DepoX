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
                            UUID storeId, @DecimalMin("0") @Digits(integer = 9, fraction = 3) BigDecimal initialStock, java.time.Instant updatedAt) {}
    public record Price(@NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal salePrice) {}
    public record Named(@NotBlank @Size(max = 80) String name) {}
    public record ImportRow(String name, String barcode, String category, String unit, BigDecimal salePrice, BigDecimal costPrice, BigDecimal vatRate, BigDecimal minStock, BigDecimal stock) {}
    public record Import(@NotNull UUID storeId, @NotEmpty @Size(max = 5000, message = "më së shumti 5000 rreshta") List<ImportRow> rows) {}

    @Access({Perm.PRODUCTS, Perm.PRICES, Perm.STOCK_VIEW, Perm.STOCK, Perm.SUPPLY, Perm.SELL})
    @GetMapping("/products")
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId) {
        var rows = db.list("""
                select p.id, p.name, p.category_id, c.name as category, p.unit, p.sale_price, p.cost_price, p.vat_rate, p.min_stock, p.scale_code, p.quick, p.updated_at,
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
            UUID id = insert(in);
            audit.log("product.create", null, id, "Produkt i ri: " + in.name() + ", " + Money.fmt(in.salePrice()));
            if (in.initialStock() != null && in.initialStock().signum() > 0) {
                Ctx.require(Perm.STOCK);
                stock.move(Ctx.store(in.storeId()), id, "initial", in.initialStock(), in.costPrice(), null, "Stoku fillestar");
            }
            return Map.of("id", id);
        });
    }

    private UUID insert(ProductIn in) {
        UUID id = db.one("""
                insert into products (name, category_id, unit, sale_price, cost_price, vat_rate, min_stock, scale_code, quick)
                values (:n, :c, :u, :s, :k, :v, :m, nullif(:sc, ''), :q) returning id""",
                "n", in.name().trim(), "c", in.categoryId(), "u", in.unit(), "s", in.salePrice(), "k", Money.nz(in.costPrice()), "v", in.vatRate(),
                "m", Money.nz(in.minStock()), "sc", in.scaleCode(), "q", in.quick()).id("id");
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

    private void priceChange(UUID id, Db.Row old, BigDecimal price) {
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

    /** Fshirje e butë: shitjet e kaluara e ruajnë produktin, ndërsa barkodi lirohet. */
    @Access(Perm.PRODUCTS)
    @DeleteMapping("/products/{id}")
    public Map<String, Object> delete(@PathVariable UUID id) {
        var p = db.one("update products set active = false, updated_at = now() where id = :id and active returning name", "id", id);
        db.exec("delete from product_barcodes where product_id = :id", "id", id);
        audit.log("product.delete", null, id, "Fshiu produktin «" + p.str("name") + "»");
        return Map.of("ok", true);
    }

    /** Importi nga CSV/Excel: produkti me barkod ekzistues përditësohet, të tjerët krijohen. Ose hyjnë të gjithë, ose asnjë. */
    @Access(Perm.PRODUCTS)
    @PostMapping("/products/import")
    public Map<String, Object> importRows(@Valid @RequestBody Import in) {
        return once.run(() -> {
            Ctx.require(Perm.PRICES);
            Ctx.store(in.storeId());
            boolean canStock = Ctx.can(Perm.STOCK);
            BigDecimal vat = db.one("select default_vat from businesses").num("defaultVat");
            var errors = new ArrayList<String>();
            var seen = new HashSet<String>();
            for (int i = 0; i < in.rows().size(); i++) {
                ImportRow r = in.rows().get(i);
                String at = "Rreshti " + (i + 1) + ": ";
                if (r.name() == null || r.name().isBlank() || r.name().length() > 160) errors.add(at + "mungon emri");
                if (bad(r.salePrice()) || r.salePrice() == null) errors.add(at + "çmimi i shitjes i pavlefshëm");
                if (bad(r.costPrice()) || bad(r.minStock()) || bad(r.stock())) errors.add(at + "numër i pavlefshëm");
                if (r.vatRate() != null && (r.vatRate().signum() < 0 || r.vatRate().intValue() > 100)) errors.add(at + "TVSH e pavlefshme");
                if (r.barcode() != null && !r.barcode().isBlank() && !seen.add(r.barcode().trim())) errors.add(at + "barkodi " + r.barcode() + " përsëritet");
                if (r.barcode() != null && r.barcode().trim().length() > 40) errors.add(at + "barkodi është shumë i gjatë");
                if (r.category() != null && r.category().trim().length() > 80) errors.add(at + "kategoria është shumë e gjatë");
                if (r.unit() != null && r.unit().trim().length() > 12) errors.add(at + "njësia është shumë e gjatë");
            }
            if (!errors.isEmpty()) throw ApiException.bad(String.join("; ", errors.subList(0, Math.min(8, errors.size()))) + (errors.size() > 8 ? "; … (" + errors.size() + " gabime)" : ""));

            var categories = new HashMap<String, UUID>();
            db.list("select id, name from categories").forEach(c -> categories.put(c.str("name").toLowerCase(), c.id("id")));
            int created = 0, updated = 0;
            for (ImportRow r : in.rows()) {
                String cat = r.category() == null ? "" : r.category().trim();
                UUID catId = cat.isEmpty() ? null : categories.computeIfAbsent(cat.toLowerCase(),
                        k -> db.one("insert into categories (name) values (:n) returning id", "n", cat).id("id"));
                String code = r.barcode() == null ? "" : r.barcode().trim();
                var existing = code.isEmpty() ? Optional.<Db.Row>empty()
                        : db.find("select p.* from products p join product_barcodes b on b.product_id = p.id where b.barcode = :c", "c", code);
                UUID id;
                if (existing.isPresent()) {
                    var old = existing.get();
                    id = old.id("id");
                    priceChange(id, old, Money.round(r.salePrice()));
                    db.exec("""
                            update products set name = :n, category_id = coalesce(:c::uuid, category_id), sale_price = :s,
                              cost_price = coalesce(:k::numeric, cost_price), updated_at = now() where id = :id""",
                            "n", r.name().trim(), "c", catId, "s", Money.round(r.salePrice()), "k", Ctx.can(Perm.COSTS) ? r.costPrice() : null, "id", id);
                    updated++;
                } else {
                    id = insert(new ProductIn(r.name(), code.isEmpty() ? List.of() : List.of(code), catId, r.unit() == null || r.unit().isBlank() ? "copë" : r.unit().trim(),
                            Money.round(r.salePrice()), r.costPrice(), r.vatRate() == null ? vat : r.vatRate(), r.minStock(), null, false, null, null, null));
                    created++;
                }
                if (canStock && r.stock() != null) stock.set(in.storeId(), id, "initial", r.stock(), r.costPrice(), null, "Import");
            }
            audit.log("product.import", in.storeId(), null, "Import: " + created + " produkte të reja, " + updated + " të përditësuara");
            return Map.of("created", created, "updated", updated);
        });
    }

    private static boolean bad(BigDecimal v) { return v != null && (v.signum() < 0 || v.compareTo(new BigDecimal(9_999_999)) > 0); }

    @Access
    @GetMapping("/categories")
    public List<Db.Row> categories() { return db.list("select id, name from categories order by name"); }

    @Access(Perm.PRODUCTS)
    @PostMapping("/categories")
    public Map<String, Object> addCategory(@Valid @RequestBody Named in) {
        return Map.of("id", db.one("insert into categories (name) values (:n) returning id", "n", in.name().trim()).id("id"));
    }

    @Access(Perm.PRODUCTS)
    @PutMapping("/categories/{id}")
    public Map<String, Object> renameCategory(@PathVariable UUID id, @Valid @RequestBody Named in) {
        db.one("update categories set name = :n where id = :id returning id", "n", in.name().trim(), "id", id);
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
