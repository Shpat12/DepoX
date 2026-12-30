package com.marketetos.supply;

import com.marketetos.core.*;
import com.marketetos.pos.ShiftService;
import com.marketetos.stock.StockService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.http.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api/supply")
@Transactional
public class SupplyController {
    private static final Set<String> FILE_TYPES = Set.of("image/jpeg", "image/png", "image/webp", "application/pdf");
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final StockService stock;
    private final ShiftService shifts;
    private final SupplierDebt debt;

    public SupplyController(Db db, Once once, Audit audit, StockService stock, ShiftService shifts, SupplierDebt debt) {
        this.debt = debt;
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.stock = stock;
        this.shifts = shifts;
    }

    public record Supplier(@NotBlank @Size(max = 120) String name, String contact, String phone, String email, String taxNumber, @Size(max = 20) String vatNumber, String address, String note) {}
    public record CatalogItem(@NotNull UUID productId, @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 4) BigDecimal price, String supplierCode) {}
    public record OrderItem(@NotNull UUID productId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty,
                            @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 4) BigDecimal unitCost) {}
    public record Order(@NotNull UUID storeId, @NotNull UUID supplierId, String note, @NotEmpty List<@Valid OrderItem> items) {}
    public record PurchaseItem(@NotNull UUID productId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty,
                               @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 4) BigDecimal unitCost, LocalDate expiryDate,
                               @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal salePrice) {}
    public record Purchase(@NotNull UUID id, @NotNull UUID storeId, @NotNull UUID supplierId, UUID orderId, String invoiceNumber, LocalDate invoiceDate, LocalDate dueDate,
                           String note, @NotEmpty List<@Valid PurchaseItem> items, @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal paidNow,
                           @Pattern(regexp = "cash|till|card|bank") String payMethod, UUID registerId, boolean confirmed) {}
    public record Payment(@NotNull UUID id, @NotNull UUID supplierId, UUID purchaseId, @NotNull UUID storeId, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount,
                          @NotNull @Pattern(regexp = "cash|till|card|bank") String method, UUID registerId, String note) {}

    // ── Distributorët ──
    @Access({Perm.SUPPLY, Perm.SUPPLY_PAY})
    @GetMapping("/suppliers")
    public List<Db.Row> suppliers() {
        return db.list("""
                select s.id, s.name, s.contact, s.phone, s.email, s.tax_number, s.vat_number, s.address, s.note,
                  coalesce(p.debt, 0) as debt, coalesce(p.overdue, 0) as overdue, p.last_purchase, (select count(*) from supplier_products x where x.supplier_id = s.id) as products
                from suppliers s left join (select supplier_id, sum(total - paid) as debt, sum(total - paid) filter (where due_date < :today) as overdue, max(invoice_date) as last_purchase
                  from purchases group by supplier_id) p on p.supplier_id = s.id where s.active order by s.name""", "today", Range.today());
    }

    @Access(Perm.SUPPLY)
    @PostMapping("/suppliers")
    public Map<String, Object> addSupplier(@Valid @RequestBody Supplier in) {
        return once.run(() -> {
            UUID id = db.one("insert into suppliers (name, contact, phone, email, tax_number, vat_number, address, note) values (:n, :c, :p, :e, :t, :v, :a, :o) returning id",
                    "n", in.name().trim(), "c", in.contact(), "p", in.phone(), "e", in.email(), "t", in.taxNumber(), "v", in.vatNumber(), "a", in.address(), "o", in.note()).id("id");
            audit.log("supplier.create", null, id, "Distributor i ri: " + in.name());
            return Map.of("id", id);
        });
    }

    @Access(Perm.SUPPLY)
    @PutMapping("/suppliers/{id}")
    public Map<String, Object> editSupplier(@PathVariable UUID id, @Valid @RequestBody Supplier in) {
        db.one("update suppliers set name = :n, contact = :c, phone = :p, email = :e, tax_number = :t, vat_number = coalesce(:v, vat_number), address = :a, note = :o where id = :id returning id",
                "n", in.name().trim(), "c", in.contact(), "p", in.phone(), "e", in.email(), "t", in.taxNumber(), "v", in.vatNumber(), "a", in.address(), "o", in.note(), "id", id);
        return Map.of("ok", true);
    }

    @Access(Perm.SUPPLY)
    @DeleteMapping("/suppliers/{id}")
    public Map<String, Object> removeSupplier(@PathVariable UUID id) {
        db.one("select id from suppliers where id = :id for no key update", "id", id); // pret pranimin që po kryhet tani
        if (db.one("select coalesce(sum(total - paid), 0) as d from purchases where supplier_id = :id", "id", id).num("d").signum() > 0)
            throw ApiException.conflict("Ky distributor ka borxh të papaguar.");
        var s = db.one("update suppliers set active = false where id = :id returning name", "id", id);
        audit.log("supplier.delete", null, id, "Fshiu distributorin " + s.str("name"));
        return Map.of("ok", true);
    }

    @Access({Perm.SUPPLY, Perm.SUPPLY_PAY})
    @GetMapping("/suppliers/{id}")
    public Map<String, Object> supplier(@PathVariable UUID id) {
        var out = new LinkedHashMap<String, Object>(db.one("select id, name, contact, phone, email, tax_number, vat_number, address, note from suppliers where id = :id", "id", id));
        out.put("catalog", db.list("""
                select x.product_id, p.name, p.unit, x.price, x.supplier_code, x.updated_at from supplier_products x join products p on p.id = x.product_id
                where x.supplier_id = :id and p.active order by p.name""", "id", id));
        out.put("purchases", db.list("select id, number, invoice_number, invoice_date, due_date, total, paid from purchases where supplier_id = :id and store_id = any(:st) and not (opening and total = 0) order by invoice_date desc, number desc limit 200", "id", id, "st", Ctx.stores(null)));
        out.put("payments", db.list("select p.id, p.amount, p.method, p.note, p.paid_at, u.full_name as user_name from supplier_payments p join users u on u.id = p.user_id where p.supplier_id = :id and p.store_id = any(:st) order by p.paid_at desc limit 200", "id", id, "st", Ctx.stores(null)));
        return out;
    }

    @Access(Perm.SUPPLY)
    @PutMapping("/suppliers/{id}/catalog")
    public Map<String, Object> catalog(@PathVariable UUID id, @Valid @RequestBody CatalogItem in) {
        catalogPrice(id, in.productId(), in.price(), in.supplierCode());
        return Map.of("ok", true);
    }

    @Access(Perm.SUPPLY)
    @DeleteMapping("/suppliers/{id}/catalog/{productId}")
    public Map<String, Object> removeCatalog(@PathVariable UUID id, @PathVariable UUID productId) {
        if (db.exec("delete from supplier_products where supplier_id = :s and product_id = :p", "s", id, "p", productId) == 0) throw ApiException.notFound("Produkti nuk është në katalog.");
        return Map.of("ok", true);
    }

    public record InvoiceName(@NotBlank @Size(max = 200) String name, @NotNull UUID productId, @NotNull @Positive @Digits(integer = 6, fraction = 3) BigDecimal factor, @Size(max = 60) String code) {}
    public record InvoiceNames(@NotNull UUID supplierId, @NotEmpty @Size(max = 500) List<@Valid InvoiceName> rows) {}

    /** Emrat që përdor ky distributor në faturat e tij, për leximin e faturës tjetër. */
    @Access(Perm.SUPPLY)
    @GetMapping("/names")
    public List<Db.Row> names(@RequestParam UUID supplierId) {
        return db.list("select n.name, n.product_id, n.factor from supplier_names n join products p on p.id = n.product_id where n.supplier_id = :s and p.active", "s", supplierId);
    }

    @Access(Perm.SUPPLY)
    @PostMapping("/names")
    public Map<String, Object> learn(@Valid @RequestBody InvoiceNames in) {
        return once.run(() -> {
            db.one("select id from suppliers where id = :id", "id", in.supplierId());
            for (var r : in.rows()) {
                db.exec("""
                        insert into supplier_names (supplier_id, name, product_id, factor) values (:s, :n, :p, :f)
                        on conflict (business_id, supplier_id, name) do update set product_id = excluded.product_id, factor = excluded.factor, updated_at = now()""",
                        "s", in.supplierId(), "n", r.name().trim(), "p", r.productId(), "f", r.factor());
                if (r.code() != null && !r.code().isBlank()) db.exec("update supplier_products set supplier_code = :c where supplier_id = :s and product_id = :p", "c", r.code().trim(), "s", in.supplierId(), "p", r.productId());
            }
            return Map.of("ok", true);
        });
    }

    private void catalogPrice(UUID supplier, UUID product, BigDecimal price, String code) {
        db.exec("""
                insert into supplier_products (supplier_id, product_id, price, supplier_code) values (:s, :p, :c, :k)
                on conflict (supplier_id, product_id) do update set price = excluded.price, supplier_code = coalesce(excluded.supplier_code, supplier_products.supplier_code), updated_at = now()""",
                "s", supplier, "p", product, "c", price, "k", code);
    }

    // ── Sugjerimet dhe porositë ──

    /** Nga kush u ble së fundi ky produkt dhe me sa; bosh kur nuk është blerë ende përmes programit. */
    @Access({Perm.SUPPLY, Perm.COSTS})
    @GetMapping("/last/{productId}")
    public Map<String, Object> last(@PathVariable UUID productId) {
        return db.find("""
                select i.unit_cost, i.qty, p.invoice_date as day, p.supplier_id, s.name as supplier from purchase_items i
                join purchases p on p.id = i.purchase_id join suppliers s on s.id = p.supplier_id
                where i.product_id = :p and p.store_id = any(:s) order by p.invoice_date desc, p.created_at desc, i.unit_cost limit 1""",
                "p", productId, "s", Ctx.stores(null)).<Map<String, Object>>map(r -> r).orElseGet(Map::of);
    }

    /** Sa duhet porositur që stoku të mjaftojë edhe N ditë, sipas shitjes mesatare të 28 ditëve të fundit. [productId]: vetëm ai, edhe kur nuk ka nevojë. */
    @Access(Perm.SUPPLY)
    @GetMapping("/suggestions")
    public List<Db.Row> suggestions(@RequestParam UUID storeId, @RequestParam(defaultValue = "14") int days, @RequestParam(required = false) UUID productId) {
        int d = Math.clamp(days, 1, 90);
        var rows = db.list("""
                select p.id as product_id, p.name, p.unit, p.min_stock, coalesce(s.qty, 0) as qty, round(coalesce(v.sold, 0) / 28, 3) as per_day,
                  coalesce(sp.price, p.cost_price) as unit_cost, sp.supplier_id, su.name as supplier,
                  ceil(greatest(p.min_stock, coalesce(v.sold, 0) / 28 * :d + p.min_stock) - greatest(coalesce(s.qty, 0), 0) - coalesce(o.ordered, 0)) as suggested
                from products p left join stock s on s.product_id = p.id and s.store_id = :s
                left join (select product_id, -sum(qty) as sold from stock_movements where store_id = :s and type in ('sale', 'void', 'return') and created_at > now() - interval '28 days' group by product_id) v on v.product_id = p.id
                left join (select i.product_id, sum(i.qty) as ordered from purchase_order_items i join purchase_orders o on o.id = i.order_id where o.store_id = :s and o.status = 'ordered' group by i.product_id) o on o.product_id = p.id
                left join lateral (select x.* from supplier_products x join suppliers y on y.id = x.supplier_id and y.active where x.product_id = p.id order by x.price, x.supplier_id limit 1) sp on true
                left join suppliers su on su.id = sp.supplier_id
                where p.active and (:p::uuid is null or p.id = :p::uuid) and (:p::uuid is not null or coalesce(s.qty, 0) + coalesce(o.ordered, 0) <= p.min_stock and (p.min_stock > 0 or v.sold > 0)
                  or coalesce(s.qty, 0) + coalesce(o.ordered, 0) < coalesce(v.sold, 0) / 28 * least(:d, 5))
                order by su.name nulls last, p.name limit 500""", "s", Ctx.store(storeId), "d", d, "p", productId);
        return productId != null ? rows : rows.stream().filter(r -> r.num("suggested").signum() > 0).toList();
    }

    @Access(Perm.SUPPLY)
    @GetMapping("/orders")
    public List<Db.Row> orders(@RequestParam(required = false) UUID storeId) {
        return db.list("""
                select o.id, o.number, o.status, o.note, o.created_at, o.store_id, st.name as store, o.supplier_id, s.name as supplier, s.phone as supplier_phone, u.full_name as created_by,
                  (select count(*) from purchase_order_items i where i.order_id = o.id) as items, (select sum(round(i.qty * i.unit_cost, 2)) from purchase_order_items i where i.order_id = o.id) as total
                from purchase_orders o join stores st on st.id = o.store_id join suppliers s on s.id = o.supplier_id join users u on u.id = o.created_by
                where o.store_id = any(:s) order by o.created_at desc limit 300""", "s", Ctx.stores(storeId));
    }

    @Access(Perm.SUPPLY)
    @GetMapping("/orders/{id}")
    public Map<String, Object> order(@PathVariable UUID id) {
        var o = db.one("select o.*, s.name as supplier, s.phone as supplier_phone, st.name as store from purchase_orders o join suppliers s on s.id = o.supplier_id join stores st on st.id = o.store_id where o.id = :id", "id", id);
        Ctx.store(o.id("storeId"));
        var out = new LinkedHashMap<String, Object>(o);
        out.put("items", db.list("select i.product_id, p.name, p.unit, i.qty, i.unit_cost from purchase_order_items i join products p on p.id = i.product_id where i.order_id = :id order by p.name", "id", id));
        return out;
    }

    private long docNo(UUID store) {
        return db.one("update stores set last_doc_no = last_doc_no + 1 where id = :s returning last_doc_no", "s", store).lng("lastDocNo");
    }

    @Access(Perm.SUPPLY)
    @PostMapping("/orders")
    public Map<String, Object> addOrder(@Valid @RequestBody Order in) {
        return once.run(() -> {
            Ctx.store(in.storeId());
            long no = docNo(in.storeId());
            var s = db.one("select name from suppliers where id = :s and active", "s", in.supplierId());
            UUID id = db.one("insert into purchase_orders (store_id, supplier_id, number, note, created_by) values (:s, :u, :n, :o, :b) returning id",
                    "s", in.storeId(), "u", in.supplierId(), "n", no, "o", in.note(), "b", Ctx.user().id()).id("id");
            for (OrderItem i : in.items())
                db.exec("insert into purchase_order_items (order_id, product_id, qty, unit_cost) values (:o, :p, :q, :c)", "o", id, "p", i.productId(), "q", i.qty(), "c", i.unitCost());
            audit.log("order.create", in.storeId(), id, "Porosia #" + no + " te " + s.str("name") + ", " + in.items().size() + " produkte");
            return Map.of("id", id, "number", no);
        });
    }

    @Access(Perm.SUPPLY)
    @PostMapping("/orders/{id}/cancel")
    public Map<String, Object> cancelOrder(@PathVariable UUID id) {
        return once.run(() -> {
            var o = db.one("select store_id, number, status from purchase_orders where id = :id for no key update", "id", id);
            Ctx.store(o.id("storeId"));
            if (!o.str("status").equals("ordered")) throw ApiException.conflict("Kjo porosi nuk mund të anulohet.");
            db.exec("update purchase_orders set status = 'cancelled' where id = :id", "id", id);
            audit.log("order.cancel", o.id("storeId"), id, "Anuloi porosinë #" + o.get("number"));
            return Map.of("ok", true);
        });
    }

    // ── Pranimi i mallit ──
    @Access(Perm.SUPPLY)
    @GetMapping("/purchases")
    public List<Db.Row> purchases(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        return db.list("""
                select p.id, p.number, p.invoice_number, p.invoice_date, p.due_date, p.total, p.paid, st.name as store, s.name as supplier, u.full_name as created_by,
                  exists (select from purchase_files f where f.purchase_id = p.id) as has_file
                from purchases p join stores st on st.id = p.store_id join suppliers s on s.id = p.supplier_id join users u on u.id = p.created_by
                where p.store_id = any(:s) and not p.opening and p.invoice_date between :from and :to order by p.invoice_date desc, p.number desc limit 500""",
                "s", Ctx.stores(storeId), "from", r.from(), "to", r.to());
    }

    @Access({Perm.SUPPLY, Perm.SUPPLY_PAY})
    @GetMapping("/purchases/{id}")
    public Map<String, Object> purchase(@PathVariable UUID id) {
        var p = db.one("""
                select p.*, s.name as supplier, st.name as store, u.full_name as created_by_name, f.filename from purchases p join suppliers s on s.id = p.supplier_id
                join stores st on st.id = p.store_id join users u on u.id = p.created_by left join purchase_files f on f.purchase_id = p.id where p.id = :id""", "id", id);
        Ctx.store(p.id("storeId"));
        var out = new LinkedHashMap<String, Object>(p);
        out.put("items", db.list("select i.product_id, x.name, x.unit, i.qty, i.unit_cost, i.expiry_date from purchase_items i join products x on x.id = i.product_id where i.purchase_id = :id order by x.name", "id", id));
        return out;
    }

    @Access(Perm.SUPPLY)
    @PostMapping("/purchases")
    public Map<String, Object> receive(@Valid @RequestBody Purchase in) {
        Ctx.store(in.storeId());
        if (db.find("select id from purchases where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        BigDecimal paidNow = Money.nz(in.paidNow());
        // Arka kyçet e para, me të njëjtin rend si te shitjet.
        UUID shift = paidNow.signum() > 0 && "till".equals(in.payMethod()) ? shifts.requireOpen(in.registerId()) : null;
        BigDecimal total = in.items().stream().map(i -> Money.round(i.qty().multiply(i.unitCost()))).reduce(Money.ZERO, BigDecimal::add);
        if (paidNow.compareTo(total) > 0) throw ApiException.bad("Pagesa është më e madhe se fatura.");
        var supplier = db.one("select name, active from suppliers where id = :s for no key update", "s", in.supplierId());
        if (!supplier.bool("active")) {
            if (Once.late().isEmpty()) throw ApiException.conflict("Distributori «" + supplier.str("name") + "» është fshirë.");
            // Malli hyri pa internet ndërsa distributori fshihej: kthehet në listë, që borxhi të shihet.
            db.exec("update suppliers set active = true where id = :s", "s", in.supplierId());
        }
        // E njëjta faturë e futur dy herë dyfishon stokun dhe borxhin. Pa internet malli ka hyrë tashmë: vetëm shënohet.
        String invoice = in.invoiceNumber() == null ? "" : in.invoiceNumber().trim();
        var same = invoice.isEmpty() ? Optional.<Db.Row>empty() : db.find("select number, invoice_date from purchases where supplier_id = :u and lower(trim(invoice_number)) = lower(:n) limit 1", "u", in.supplierId(), "n", invoice);
        if (same.isPresent() && !in.confirmed() && Once.late().isEmpty())
            throw new ApiException(409, "duplicate_invoice", "Fatura «" + invoice + "» nga " + supplier.str("name") + " është pranuar një herë (pranimi #" + same.get().get("number") + ").");
        long no = docNo(in.storeId());
        db.exec("""
                insert into purchases (id, store_id, supplier_id, order_id, number, invoice_number, invoice_date, due_date, total, note, created_by, created_at)
                values (:id, :s, :u, :o, :n, :in, :d, :due, :t, :note, :b, :at)""", "id", in.id(), "s", in.storeId(), "u", in.supplierId(), "o", in.orderId(), "n", no,
                "in", in.invoiceNumber(), "d", in.invoiceDate() == null ? Range.day(Once.at()) : in.invoiceDate(), "due", in.dueDate(), "t", total, "note", in.note(), "b", Ctx.user().id(), "at", Once.at());
        for (PurchaseItem i : in.items().stream().sorted(Comparator.comparing(PurchaseItem::productId)).toList()) {
            db.exec("insert into purchase_items (purchase_id, product_id, qty, unit_cost, expiry_date) values (:id, :p, :q, :c, :e)",
                    "id", in.id(), "p", i.productId(), "q", i.qty(), "c", i.unitCost(), "e", i.expiryDate());
            averageCost(i);
            stock.move(in.storeId(), i.productId(), "purchase", i.qty(), i.unitCost(), in.id(), supplier.str("name"));
            catalogPrice(in.supplierId(), i.productId(), i.unitCost(), null);
        }
        if (in.orderId() != null && db.exec("update purchase_orders set status = 'received' where id = :o and store_id = :s and supplier_id = :u and status = 'ordered'",
                "o", in.orderId(), "s", in.storeId(), "u", in.supplierId()) == 0) throw ApiException.conflict("Porosia është pranuar ose anuluar tashmë.");
        audit.log("purchase.receive", in.storeId(), in.id(), "Pranoi mall nga " + supplier.str("name") + ": " + in.items().size() + " produkte, " + Money.fmt(total) + (same.isPresent() ? " (fatura «" + invoice + "» ishte pranuar edhe më parë)" : ""));
        if (paidNow.signum() > 0) {
            if (in.payMethod() == null) throw ApiException.bad("Zgjidhni mënyrën e pagesës.");
            pay(new Payment(UUID.randomUUID(), in.supplierId(), in.id(), in.storeId(), paidNow, in.payMethod(), in.registerId(), "Me pranimin #" + no), shift);
        }
        return Map.of("id", in.id(), "number", no, "total", total);
    }

    /** Kosto mesatare e ponderuar, mbi stokun e të gjitha pikave. */
    private void averageCost(PurchaseItem i) {
        var p = db.one("select name, cost_price, sale_price from products where id = :p for no key update", "p", i.productId());
        BigDecimal have = db.one("select coalesce(sum(greatest(qty, 0)), 0) as q from stock where product_id = :p", "p", i.productId()).num("q");
        BigDecimal cost = have.multiply(p.num("costPrice")).add(i.qty().multiply(i.unitCost())).divide(have.add(i.qty()), 4, RoundingMode.HALF_UP);
        BigDecimal price = i.salePrice() == null ? p.num("salePrice") : i.salePrice();
        if (price.compareTo(p.num("salePrice")) != 0) {
            Ctx.require(Perm.PRICES);
            audit.log("product.price", null, i.productId(), "Çmimi i «" + p.str("name") + "»: " + Money.fmt(p.num("salePrice")) + " → " + Money.fmt(price) + " (gjatë pranimit)");
        }
        db.exec("update products set cost_price = :c, sale_price = :s, updated_at = now() where id = :p", "c", cost, "s", price, "p", i.productId());
    }

    // ── Fatura e skanuar ──
    @Access(Perm.SUPPLY)
    @PostMapping("/purchases/{id}/file")
    public Map<String, Object> upload(@PathVariable UUID id, @RequestParam MultipartFile file) throws IOException {
        Ctx.store(db.one("select store_id from purchases where id = :id", "id", id).id("storeId"));
        if (!FILE_TYPES.contains(String.valueOf(file.getContentType()))) throw ApiException.bad("Lejohen vetëm foto (JPG, PNG, WEBP) ose PDF.");
        byte[] data = file.getBytes();
        if (!looksLike(file.getContentType(), data)) throw ApiException.bad("Skedari është i dëmtuar ose nuk është foto apo PDF.");
        String name = Objects.requireNonNullElse(file.getOriginalFilename(), "fatura");
        db.exec("""
                insert into purchase_files (purchase_id, filename, content_type, data) values (:id, :n, :t, :d)
                on conflict (purchase_id) do update set filename = excluded.filename, content_type = excluded.content_type, data = excluded.data, created_at = now()""",
                "id", id, "n", name.substring(0, Math.min(name.length(), 150)), "t", file.getContentType(), "d", data);
        return Map.of("ok", true);
    }

    /** Lloji lexohet nga vetë përmbajtja: një program i maskuar si foto nuk ruhet dhe nuk u hapet të tjerëve. */
    private static boolean looksLike(String type, byte[] d) {
        String head = new String(d, 0, Math.min(d.length, 12), StandardCharsets.ISO_8859_1);
        return switch (type) {
            case "image/jpeg" -> head.startsWith("\u00ff\u00d8\u00ff");
            case "image/png" -> head.startsWith("\u0089PNG\r\n");
            case "image/webp" -> head.startsWith("RIFF") && head.endsWith("WEBP");
            default -> head.startsWith("%PDF-");
        };
    }

    @Access({Perm.SUPPLY, Perm.SUPPLY_PAY})
    @GetMapping("/purchases/{id}/file")
    public ResponseEntity<byte[]> download(@PathVariable UUID id) {
        Ctx.store(db.one("select store_id from purchases where id = :id", "id", id).id("storeId"));
        var f = db.one("select filename, content_type, data from purchase_files where purchase_id = :id", "id", id);
        return ResponseEntity.ok().contentType(MediaType.parseMediaType(f.str("contentType")))
                .header(HttpHeaders.CONTENT_DISPOSITION, ContentDisposition.attachment().filename(f.str("filename"), StandardCharsets.UTF_8).build().toString())
                .body((byte[]) f.get("data"));
    }

    // ── Pagesat ndaj distributorëve ──
    @Access(Perm.SUPPLY_PAY)
    @PostMapping("/payments")
    public Map<String, Object> addPayment(@Valid @RequestBody Payment in) {
        Ctx.store(in.storeId());
        if (db.find("select id from supplier_payments where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        pay(in, in.method().equals("till") ? shifts.requireOpen(in.registerId()) : null);
        return Map.of("id", in.id());
    }

    /** Pagesa mbulon faturën e zgjedhur, ose faturat më të vjetra me radhë. */
    private void pay(Payment in, UUID shift) {
        var s = db.one("select name from suppliers where id = :s", "s", in.supplierId());
        if (shift != null && !db.one("select store_id from shifts where id = :s", "s", shift).id("storeId").equals(in.storeId())) throw ApiException.bad("Arka i takon një pike tjetër.");
        BigDecimal left = debt.cover(in.supplierId(), in.purchaseId(), in.amount());
        if (left.signum() > 0) throw ApiException.bad("Pagesa është " + Money.fmt(left) + " më e madhe se borxhi.");
        db.exec("insert into supplier_payments (id, supplier_id, store_id, amount, method, shift_id, note, user_id, paid_at) values (:id, :s, :st, :a, :m, :sh, :n, :u, :at)",
                "id", in.id(), "s", in.supplierId(), "st", in.storeId(), "a", in.amount(), "m", in.method(), "sh", shift, "n", in.note(), "u", Ctx.user().id(), "at", Once.at());
        if (shift != null) shifts.cash(shift, "supplier_payment", in.amount().negate(), "Pagesë: " + s.str("name"), in.id());
        audit.log("supplier.payment", in.storeId(), in.supplierId(), "Pagoi " + Money.fmt(in.amount()) + " te " + s.str("name"));
    }
}
