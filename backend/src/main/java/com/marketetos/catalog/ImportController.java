package com.marketetos.catalog;

import com.marketetos.core.*;
import com.marketetos.stock.StockService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.*;

/** Importi i produkteve nga një program tjetër. Aplikacioni e lexon skedarin; këtu vijnë vetëm rreshtat e zgjedhur. */
@RestController
@RequestMapping("/api/products/import")
@Transactional
public class ImportController {
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final StockService stock;
    private final ProductController products;

    public ImportController(Db db, Once once, Audit audit, StockService stock, ProductController products) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.stock = stock;
        this.products = products;
    }

    /** productId: produkti që u njoh në aplikacion; përndryshe njihet nga barkodi. Fushat bosh nuk ndryshojnë te produkti që ekziston. */
    public record Row(UUID productId, String name, String barcode, @Size(max = 50) List<@Size(max = 40) String> barcodes, String category, String unit, BigDecimal salePrice, BigDecimal costPrice, BigDecimal vatRate, BigDecimal minStock, BigDecimal stock) {}
    /** stock: «all» e vendos stokun te të gjitha, «new» vetëm te produktet e reja, «none» askund. */
    public record Import(@NotNull UUID storeId, @Pattern(regexp = "all|new|none") String stock, @NotEmpty @Size(max = 20000, message = "më së shumti 20.000 rreshta") List<@NotNull Row> rows) {}

    private static boolean bad(BigDecimal v) { return v != null && (v.signum() < 0 || v.compareTo(new BigDecimal(9_999_999)) > 0); }
    private static boolean blank(String s) { return s == null || s.isBlank(); }

    private static List<String> codes(Row r) {
        var out = new LinkedHashSet<String>();
        if (!blank(r.barcode())) out.add(r.barcode().trim());
        if (r.barcodes() != null) r.barcodes().stream().filter(c -> !blank(c)).map(String::trim).forEach(out::add);
        return List.copyOf(out);
    }

    /** Ose hyjnë të gjithë rreshtat, ose asnjë. */
    @Access(Perm.PRODUCTS)
    @PostMapping
    public Map<String, Object> importRows(@Valid @RequestBody Import in) {
        return once.run(() -> {
            Ctx.require(Perm.PRICES);
            UUID store = Ctx.store(in.storeId());
            boolean canStock = Ctx.can(Perm.STOCK) && !"none".equals(in.stock()), costs = Ctx.can(Perm.COSTS);
            BigDecimal vat = db.one("select default_vat from businesses").num("defaultVat");
            var errors = new ArrayList<String>();
            var seen = new HashSet<String>();
            for (int i = 0; i < in.rows().size(); i++) {
                Row r = in.rows().get(i);
                String at = "Rreshti " + (i + 1) + ": ";
                if (r.name() != null && r.name().length() > 160) errors.add(at + "emri është shumë i gjatë");
                if (bad(r.salePrice())) errors.add(at + "çmimi i shitjes i pavlefshëm");
                if (bad(r.costPrice()) || bad(r.minStock()) || bad(r.stock())) errors.add(at + "numër i pavlefshëm");
                if (r.vatRate() != null && (r.vatRate().signum() < 0 || r.vatRate().compareTo(BigDecimal.valueOf(100)) > 0)) errors.add(at + "TVSH e pavlefshme");
                for (String c : codes(r)) {
                    if (!seen.add(c)) errors.add(at + "barkodi " + c + " përsëritet");
                    if (c.length() > 40) errors.add(at + "barkodi është shumë i gjatë");
                }
                if (r.category() != null && r.category().trim().length() > 80) errors.add(at + "kategoria është shumë e gjatë");
                if (r.unit() != null && r.unit().trim().length() > 12) errors.add(at + "njësia është shumë e gjatë");
            }
            refuse(errors);

            UUID run = db.one("insert into imports (store_id, user_id) values (:s, :u) returning id", "s", store, "u", Ctx.user().id()).id("id");
            var categories = new HashMap<String, UUID>();
            db.list("select id, name from categories").forEach(c -> categories.put(c.str("name").toLowerCase(), c.id("id")));
            var done = new HashSet<UUID>();
            int created = 0, updated = 0;
            for (int i = 0; i < in.rows().size(); i++) {
                Row r = in.rows().get(i);
                String at = "Rreshti " + (i + 1) + ": ";
                var codes = codes(r);
                UUID id = r.productId();
                for (String c : codes) {
                    var owner = db.find("select product_id from product_barcodes where barcode = :c", "c", c);
                    if (owner.isPresent() && id != null && !owner.get().id("productId").equals(id)) errors.add(at + "barkodi " + c + " i takon një produkti tjetër");
                    if (owner.isPresent() && id == null) id = owner.get().id("productId");
                }
                Db.Row old = id == null ? null : db.find("select * from products where id = :id and active for no key update", "id", id).orElse(null);
                if (id != null && old == null) errors.add(at + "produkti nuk ekziston më");
                if (id == null && blank(r.name())) errors.add(at + "mungon emri");
                if (id == null && r.salePrice() == null) errors.add(at + "mungon çmimi i shitjes");
                if (id != null && !done.add(id)) errors.add(at + "i përket të njëjtit produkt si një rresht tjetër");
                if (!errors.isEmpty()) refuse(errors);

                String cat = blank(r.category()) ? "" : r.category().trim();
                UUID catId = cat.isEmpty() ? null : categories.computeIfAbsent(cat.toLowerCase(), k -> db.one("insert into categories (name) values (:n) returning id", "n", cat).id("id"));
                var added = new ArrayList<String>();
                if (old != null) {
                    BigDecimal price = r.salePrice() == null ? old.num("salePrice") : Money.round(r.salePrice());
                    products.priceChange(id, old, price);
                    db.exec("""
                            update products set name = coalesce(:n, name), category_id = coalesce(:c::uuid, category_id), sale_price = :s, cost_price = coalesce(:k::numeric, cost_price),
                              vat_rate = coalesce(:v::numeric, vat_rate), min_stock = coalesce(:m::numeric, min_stock), updated_at = now() where id = :id""",
                            "n", blank(r.name()) ? null : r.name().trim(), "c", catId, "s", price, "k", costs ? r.costPrice() : null, "v", r.vatRate(), "m", r.minStock(), "id", id);
                    for (String c : codes) if (db.exec("insert into product_barcodes (barcode, product_id) values (:c, :id) on conflict do nothing", "c", c, "id", id) > 0) added.add(c);
                    updated++;
                } else {
                    id = products.insert(new ProductController.ProductIn(r.name(), codes, catId, blank(r.unit()) ? "copë" : r.unit().trim(),
                            Money.round(r.salePrice()), costs ? r.costPrice() : null, r.vatRate() == null ? vat : r.vatRate(), r.minStock(), null, false, null, null, null, null));
                    created++;
                }
                BigDecimal delta = BigDecimal.ZERO;
                if (canStock && r.stock() != null && (old == null || !"new".equals(in.stock()))) delta = stock.set(store, id, "initial", r.stock(), r.costPrice(), run, "Import");
                db.exec("insert into import_rows (import_id, product_id, before, after, barcodes, stock_delta) select :i, :p, " + (old == null ? "null" : "jsonb_build_object('name', :n::text, 'category_id', :c::uuid, 'sale_price', :s::numeric, 'cost_price', :k::numeric, 'vat_rate', :v::numeric, 'min_stock', :m::numeric)")
                                + ", jsonb_build_object('name', name, 'category_id', category_id, 'sale_price', sale_price, 'cost_price', cost_price, 'vat_rate', vat_rate, 'min_stock', min_stock), :b, :d from products where id = :p",
                        "i", run, "p", id, "n", old == null ? null : old.str("name"), "c", old == null ? null : old.get("categoryId"), "s", old == null ? null : old.num("salePrice"), "k", old == null ? null : old.num("costPrice"),
                        "v", old == null ? null : old.num("vatRate"), "m", old == null ? null : old.num("minStock"), "b", added.toArray(String[]::new), "d", delta);
            }
            db.exec("update imports set created = :c, updated = :u where id = :id", "c", created, "u", updated, "id", run);
            audit.log("product.import", store, run, "Import: " + created + " produkte të reja, " + updated + " të përditësuara");
            return Map.of("id", run, "created", created, "updated", updated);
        });
    }

    private static void refuse(List<String> errors) {
        if (!errors.isEmpty()) throw ApiException.bad(String.join("; ", errors.subList(0, Math.min(8, errors.size()))) + (errors.size() > 8 ? "; … (" + errors.size() + " gabime)" : ""));
    }

    @Access(Perm.PRODUCTS)
    @GetMapping
    public List<Db.Row> recent() {
        return db.list("""
                select i.id, i.created, i.updated, i.created_at, i.undone_at, s.name as store, u.full_name as user_name, i.undone_at is null and i.created_at > now() - interval '7 days' as can_undo
                from imports i join stores s on s.id = i.store_id join users u on u.id = i.user_id where i.store_id = any(:s) order by i.created_at desc limit 10""", "s", Ctx.stores(null));
    }

    /**
     * Kthen vetëm atë që nuk ka ndryshuar pas importit: një çmim i vendosur më vonë, ose një produkt që është shitur, mbetet.
     */
    @Access(Perm.PRODUCTS)
    @PostMapping("/{id}/undo")
    public Map<String, Object> undo(@PathVariable UUID id) {
        return once.run(() -> {
            var run = db.one("select * from imports where id = :id for no key update", "id", id);
            Ctx.require(Perm.PRICES);
            UUID store = Ctx.store(run.id("storeId"));
            if (run.get("undoneAt") != null) throw ApiException.conflict("Ky import është kthyer tashmë.");
            if (run.time("createdAt").isBefore(java.time.Instant.now().minus(java.time.Duration.ofDays(7)))) throw ApiException.conflict("Importi kthehet mbrapsht vetëm brenda 7 ditësh.");
            var rows = db.list("select product_id, before is null as fresh, barcodes, stock_delta from import_rows where import_id = :id order by product_id", "id", id);
            if (rows.stream().anyMatch(r -> r.num("stockDelta").signum() != 0)) Ctx.require(Perm.STOCK);
            int removed = 0, restored = 0, kept = 0;
            for (var r : rows) {
                UUID p = r.id("productId");
                if (r.bool("fresh") && db.find("select 1 as x from stock_movements where product_id = :p and ref_id is distinct from :i limit 1", "p", p, "i", id).isPresent()) {
                    kept++;
                    continue;
                }
                if (r.num("stockDelta").signum() != 0) stock.move(store, p, "adjust", r.num("stockDelta").negate(), null, id, "Importi u kthye mbrapsht");
                for (String c : r.strings("barcodes")) db.exec("delete from product_barcodes where barcode = :c and product_id = :p", "c", c, "p", p);
                if (r.bool("fresh")) {
                    db.exec("update products set active = false, updated_at = now() where id = :p", "p", p);
                    db.exec("delete from product_barcodes where product_id = :p", "p", p);
                    removed++;
                } else {
                    var set = new StringBuilder();
                    for (String[] f : new String[][]{{"name", "text"}, {"category_id", "uuid"}, {"sale_price", "numeric"}, {"cost_price", "numeric"}, {"vat_rate", "numeric"}, {"min_stock", "numeric"}})
                        set.append("%1$s = case when p.%1$s is not distinct from (i.after->>'%1$s')::%2$s then (i.before->>'%1$s')::%2$s else p.%1$s end, ".formatted(f[0], f[1]));
                    var old = db.one("select name, sale_price from products where id = :p", "p", p);
                    var now = db.one("update products p set " + set + "updated_at = now() from import_rows i where i.import_id = :i and i.product_id = p.id and p.id = :p returning p.sale_price", "i", id, "p", p);
                    products.priceChange(p, old, now.num("salePrice"));
                    restored++;
                }
            }
            db.exec("update imports set undone_at = now() where id = :id", "id", id);
            audit.log("product.import.undo", store, id, "Ktheu importin mbrapsht: " + removed + " produkte u hoqën, " + restored + " u kthyen si ishin" + (kept > 0 ? ", " + kept + " mbetën sepse janë përdorur" : ""));
            return Map.of("removed", removed, "restored", restored, "kept", kept);
        });
    }
}
