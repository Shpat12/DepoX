package com.marketetos.pos;

import com.marketetos.core.*;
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
    private final SaleService sales;

    public SaleController(Db db, SaleService sales) {
        this.db = db;
        this.sales = sales;
    }

    public record Reason(@NotBlank(message = "shkruani arsyen") String reason) {}

    /** Gjithçka që i duhet arkës për të punuar edhe pa internet. */
    @Access(Perm.SELL)
    @GetMapping("/pos/catalog")
    public Map<String, Object> catalog(@RequestParam UUID storeId) {
        Ctx.store(storeId);
        var out = new LinkedHashMap<String, Object>();
        out.put("products", db.list("""
                select p.id, p.name, p.category_id, p.unit, p.sale_price, p.vat_rate, p.scale_code, p.quick, coalesce(s.qty, 0) as qty,
                  coalesce((select array_agg(b.barcode) from product_barcodes b where b.product_id = p.id), '{}') as barcodes
                from products p left join stock s on s.product_id = p.id and s.store_id = :s where p.active order by p.name""", "s", storeId));
        out.put("categories", db.list("select id, name from categories order by name"));
        out.put("registers", db.list("""
                select r.id, r.name, sh.id as shift_id, sh.opened_at, u.full_name as opened_by from registers r
                left join shifts sh on sh.register_id = r.id and sh.closed_at is null left join users u on u.id = sh.opened_by
                where r.store_id = :s and r.active order by r.name""", "s", storeId));
        out.put("customers", !Ctx.can(Perm.CREDIT) ? List.of() : db.list("""
                select c.id, c.name, c.phone, c.credit_limit, coalesce((select sum(amount) from customer_ledger l where l.customer_id = c.id), 0) as balance
                from customers c where c.active order by c.name"""));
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
                 and (:st = '' or (:st = 'returned' and exists (select from returns r where r.sale_id = s.id)) or s.status = :st)
                 and (:m = '' or exists (select from sale_payments p where p.sale_id = s.id and p.method = :m))
                 and (:q = '' or s.number = :n::bigint or exists (select from sale_items i where i.sale_id = s.id and i.name ilike :like))""";
        Object[] p = {"stores", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz(), "u", who, "st", status, "m", method, "q", q.trim(), "n", number, "h1", fromHour, "h2", toHour,
                "like", "%" + q.trim().replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%", "off", Math.max(page, 0) * 100};
        var out = new LinkedHashMap<String, Object>();
        out.put("totals", db.one("select count(*) as count, coalesce(sum(s.total) filter (where s.status = 'completed'), 0) as total" + where, p));
        out.put("rows", db.list("select s.id, s.number, s.sold_at, s.total, s.discount, s.status, s.offline, st.name as store, u.full_name as user_name, c.name as customer,"
                + " (select string_agg(p.method, ',' order by p.method) from sale_payments p where p.sale_id = s.id) as methods,"
                + " (select count(*) from sale_items i where i.sale_id = s.id) as items,"
                + " (select coalesce(sum(r.total), 0) from returns r where r.sale_id = s.id) as returned"
                + where.replace("from sales s where", "from sales s join stores st on st.id = s.store_id join users u on u.id = s.user_id left join customers c on c.id = s.customer_id where")
                + " order by s.sold_at desc, s.number desc limit 100 offset :off", p));
        return out;
    }

    @Access({Perm.SALES_VIEW, Perm.SELL})
    @GetMapping("/sales/{id}")
    public Map<String, Object> detail(@PathVariable UUID id) {
        var s = db.one("""
                select s.*, u.full_name as user_name, st.name as store, r.name as register, c.name as customer, v.full_name as voided_by_name, sh.closed_at as shift_closed_at
                from sales s join users u on u.id = s.user_id join stores st on st.id = s.store_id join registers r on r.id = s.register_id
                join shifts sh on sh.id = s.shift_id left join customers c on c.id = s.customer_id left join users v on v.id = s.voided_by where s.id = :id""", "id", id);
        Ctx.store(s.id("storeId"));
        if (!Ctx.can(Perm.SALES_VIEW) && !s.id("userId").equals(Ctx.user().id())) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
        var out = new LinkedHashMap<String, Object>(s);
        out.put("items", db.list("select id, product_id, name, unit, qty, unit_price, discount, total, vat_rate, returned_qty from sale_items where sale_id = :id order by name", "id", id));
        out.put("payments", db.list("select method, amount from sale_payments where sale_id = :id", "id", id));
        out.put("returns", db.list("select r.id, r.created_at, r.total, r.method, r.reason, r.restock, u.full_name as user_name from returns r join users u on u.id = r.user_id where r.sale_id = :id order by r.created_at", "id", id));
        return out;
    }

    @Access(Perm.SALES_VOID)
    @PostMapping("/sales/{id}/void")
    public Map<String, Object> voidSale(@PathVariable UUID id, @Valid @RequestBody Reason in) {
        sales.voidSale(id, in.reason());
        return Map.of("ok", true);
    }

    @Access(Perm.SALES_REFUND)
    @PostMapping("/sales/{id}/return")
    public Map<String, Object> giveBack(@PathVariable UUID id, @Valid @RequestBody SaleService.Return in) { return sales.giveBack(id, in); }
}
