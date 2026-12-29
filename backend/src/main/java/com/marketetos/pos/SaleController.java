package com.marketetos.pos;

import com.marketetos.core.*;
import com.marketetos.fiscal.FiscalService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api")
@Transactional
public class SaleController {
    private final Db db;
    private final Once once;
    private final SaleService sales;

    public SaleController(Db db, Once once, SaleService sales) {
        this.db = db;
        this.once = once;
        this.sales = sales;
    }

    public record Reason(@NotBlank(message = "shkruani arsyen") String reason, @Valid FiscalService.Coupon fiscal) {}

    /** Gjithçka që i duhet arkës për të punuar edhe pa internet. */
    @Access(Perm.SELL)
    @GetMapping("/pos/catalog")
    public Map<String, Object> catalog(@RequestParam UUID storeId) {
        Ctx.store(storeId);
        var out = new LinkedHashMap<String, Object>();
        out.put("products", db.list("""
                select p.id, p.name, p.category_id, (select c.name from categories c where c.id = p.category_id) as category, (select c.fiscal_code from categories c where c.id = p.category_id) as fiscal_code, p.unit, p.sale_price, p.vat_rate, p.scale_code, p.quick, p.price_at, coalesce(s.qty, 0) as qty,
                  coalesce((select array_agg(b.barcode) from product_barcodes b where b.product_id = p.id), '{}') as barcodes
                from products p left join stock s on s.product_id = p.id and s.store_id = :s where p.active order by p.name""", "s", storeId));
        out.put("categories", db.list("select id, name from categories order by name"));
        out.put("registers", db.list("""
                select r.id, r.name, r.fiscal_key, r.fiscal_serial, sh.id as shift_id, sh.opened_at, u.full_name as opened_by from registers r
                left join shifts sh on sh.register_id = r.id and sh.closed_at is null left join users u on u.id = sh.opened_by
                where r.store_id = :s and r.active order by r.name""", "s", storeId));
        // Pa të drejtën për borxh shihen vetëm bizneset, për faturën tatimore, dhe pa borxhin e tyre.
        out.put("customers", db.list("select c.id, c.name, c.phone, c.company, c.tax_number, c.vat_number, c.address, c.due_days" + (Ctx.can(Perm.CREDIT) ? ", c.credit_limit, coalesce((select sum(amount) from customer_ledger l where l.customer_id = c.id), 0) as balance" : "")
                + " from customers c where c.active" + (Ctx.can(Perm.CREDIT) ? "" : " and c.company") + " order by c.name"));
        return out;
    }

    @Access(Perm.SELL)
    @PostMapping("/sales")
    public Map<String, Object> sell(@Valid @RequestBody SaleService.Sale in) { return sales.sell(in); }

    @Access({Perm.SALES_VIEW, Perm.SELL})
    @GetMapping("/sales")
    public Map<String, Object> list(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from,
                                    @RequestParam(required = false) LocalDate to, @RequestParam(required = false) UUID userId,
                                    @RequestParam(defaultValue = "") String status, @RequestParam(defaultValue = "") String method,
                                    @RequestParam(defaultValue = "") String q, @RequestParam(defaultValue = "0") int page,
                                    @RequestParam(defaultValue = "0") int fromHour, @RequestParam(defaultValue = "24") int toHour) {
        Range r = Range.of(from, to);
        UUID who = Ctx.can(Perm.SALES_VIEW) ? userId : Ctx.user().id();
        Long number = q.matches("#?\\d{1,15}") ? Long.valueOf(q.replace("#", "")) : null;
        String where = " from sales s where s.store_id = any(:stores) and " + Range.on("s.sold_at") + """
                 and (:u::uuid is null or s.user_id = :u::uuid)
                 and ((:h1 <= 0 and :h2 >= 24) or (extract(hour from s.sold_at at time zone :tz) >= :h1 and extract(hour from s.sold_at at time zone :tz) < :h2))
                 and (:st = '' or (:st = 'returned' and exists (select from returns r where r.sale_id = s.id)) or (:st = 'uncouponed' and exists (select from sales x where x.id = s.id and """ + FiscalService.MISSING + """
                 )) or (:st = 'invoiced' and s.doc is not null) or s.status = :st)
                 and (:m = '' or exists (select from sale_payments p where p.sale_id = s.id and p.method = :m))
                 and (:q = '' or s.number = :n::bigint or s.delivery_no ilike :q or exists (select from invoice_sales v join invoices f on f.id = v.invoice_id where v.sale_id = s.id and f.number = :q) or exists (select from sale_items i where i.sale_id = s.id and i.name ilike :like))""";
        Object[] p = {"stores", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz(), "u", who, "st", status, "m", method, "q", q.trim(), "n", number, "h1", fromHour, "h2", toHour,
                "like", "%" + q.trim().replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%", "off", Math.max(page, 0) * 100};
        var out = new LinkedHashMap<String, Object>();
        out.put("totals", db.one("select count(*) as count, coalesce(sum(s.total) filter (where s.status = 'completed'), 0) as total" + where, p));
        out.put("rows", db.list("select s.id, s.number, s.sold_at, s.total, s.discount, s.status, s.offline, st.name as store, u.full_name as user_name, c.name as customer,"
                + " (select string_agg(p.method, ',' order by p.method) from sale_payments p where p.sale_id = s.id) as methods,"
                + " (select count(*) from sale_items i where i.sale_id = s.id) as items,"
                + " (select coalesce(sum(r.total), 0) from returns r where r.sale_id = s.id) as returned, s.doc, s.delivery_no, (select f.number from invoice_sales v join invoices f on f.id = v.invoice_id where v.sale_id = s.id) as invoice"
                + where.replace("from sales s where", "from sales s join stores st on st.id = s.store_id join users u on u.id = s.user_id left join customers c on c.id = s.customer_id where")
                + " order by s.sold_at desc, s.number desc limit 100 offset :off", p));
        return out;
    }

    @Access({Perm.SALES_VIEW, Perm.SELL})
    @GetMapping("/sales/{id}")
    public Map<String, Object> detail(@PathVariable UUID id) {
        var out = details(new UUID[]{id}).stream().findFirst().orElseThrow(() -> ApiException.notFound("Shitja nuk u gjet."));
        Ctx.store((UUID) out.get("storeId"));
        if (!Ctx.can(Perm.SALES_VIEW) && !Ctx.user().id().equals(out.get("userId"))) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
        return out;
    }

    /** Shitjet e tri ditëve të fundit me gjithë rreshtat: pajisja i ruan, që kthimi i mallit të bëhet edhe pa internet. */
    @Access({Perm.SALES_REFUND, Perm.SALES_VOID})
    @GetMapping("/sales/recent")
    public List<Map<String, Object>> recent(@RequestParam(required = false) UUID storeId) {
        return details(db.list("select id from sales where store_id = any(:s) and status = 'completed' and sold_at > now() - interval '3 days' and (:all or user_id = :u) order by sold_at desc limit 600",
                "s", Ctx.stores(storeId), "all", Ctx.can(Perm.SALES_VIEW), "u", Ctx.user().id()).stream().map(r -> r.id("id")).toArray(UUID[]::new));
    }

    private List<Map<String, Object>> details(UUID[] ids) {
        var parts = new LinkedHashMap<String, List<Db.Row>>();
        parts.put("items", db.list("select sale_id, id, product_id, name, unit, qty, unit_price, discount, total, vat_rate, vat, returned_qty from sale_items where sale_id = any(:ids) order by name, id", "ids", ids));
        parts.put("payments", db.list("select sale_id, method, amount from sale_payments where sale_id = any(:ids)", "ids", ids));
        parts.put("returns", db.list("select r.sale_id, r.id, r.created_at, r.total, r.method, r.reason, r.restock, u.full_name as user_name, u.staff_no from returns r join users u on u.id = r.user_id where r.sale_id = any(:ids) order by r.created_at", "ids", ids));
        parts.put("returnItems", db.list("select r.sale_id, i.return_id, i.sale_item_id, i.qty, i.total from return_items i join returns r on r.id = i.return_id where r.sale_id = any(:ids) order by i.id", "ids", ids));
        parts.put("coupons", db.list("select sale_id, type, coupon_no as no, reference_no as reference, verification_no, qr, status, transaction_no, mode, issued_at, id, return_id, day_no, offline, printed, error, pos, branch from fiscal_coupons where sale_id = any(:ids) and status <> 'replaced' order by issued_at", "ids", ids));
        parts.put("invoices", db.list("select v.sale_id, i.id, i.kind, i.number, i.issued_at, i.total, null::uuid as return_id from invoice_sales v join invoices i on i.id = v.invoice_id where v.sale_id = any(:ids) union all"
                + " select i.sale_id, i.id, i.kind, i.number, i.issued_at, i.total, i.return_id from invoices i where i.sale_id = any(:ids) order by issued_at, number", "ids", ids));
        var by = new HashMap<String, Map<Object, List<Db.Row>>>();
        parts.forEach((k, rows) -> by.put(k, rows.stream().collect(java.util.stream.Collectors.groupingBy(r -> r.remove("saleId")))));
        return db.list("""
                select s.*, exists (select from sales x where x.id = s.id and """ + FiscalService.MISSING + """
                ) as coupon_due, u.full_name as user_name, u.staff_no, v.staff_no as voided_by_no, st.name as store, r.name as register, c.name as customer, v.full_name as voided_by_name, sh.closed_at as shift_closed_at
                from sales s join users u on u.id = s.user_id join stores st on st.id = s.store_id join registers r on r.id = s.register_id
                join shifts sh on sh.id = s.shift_id left join customers c on c.id = s.customer_id left join users v on v.id = s.voided_by where s.id = any(:ids) order by s.sold_at desc""", "ids", ids).stream().map(s -> {
            Map<String, Object> out = new LinkedHashMap<>(s);
            parts.keySet().forEach(k -> out.put(k, by.get(k).getOrDefault(s.id("id"), List.of())));
            return out;
        }).toList();
    }

    @Access(Perm.SALES_VOID)
    @PostMapping("/sales/{id}/void")
    public Map<String, Object> voidSale(@PathVariable UUID id, @Valid @RequestBody Reason in) {
        return once.run(() -> {
            sales.voidSale(id, in.reason(), in.fiscal());
            return Map.of("ok", true);
        });
    }

    @Access(Perm.SALES_REFUND)
    @PostMapping("/sales/{id}/return")
    public Map<String, Object> giveBack(@PathVariable UUID id, @Valid @RequestBody SaleService.Return in) { return sales.giveBack(id, in); }
}
