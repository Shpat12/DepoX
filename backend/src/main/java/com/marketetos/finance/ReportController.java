package com.marketetos.finance;

import com.marketetos.core.*;
import com.marketetos.stock.StockController;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api")
@Transactional
public class ReportController {
    private final Db db;

    public ReportController(Db db) { this.db = db; }

    /**
     * Çdo rresht i shitur (+) dhe i kthyer (-). Fitimi llogaritet pa TVSH; kur malli i kthyer nuk futet në stok
     * (i dëmtuar), kostoja e tij mbetet shpenzim.
     */
    private static final String LINES = """
            with lines as (
              select s.store_id, s.id as sale_id, s.user_id, s.sold_at as at, i.product_id, i.qty, i.total, i.total / (1 + i.vat_rate / 100) as net, i.qty * i.unit_cost / (1 + i.vat_rate / 100) as cost
              from sales s join sale_items i on i.sale_id = s.id where s.status = 'completed' and s.store_id = any(:stores) and %s
              union all
              select r.store_id, null, s.user_id, r.created_at, i.product_id, -i.qty, -i.total, -i.total / (1 + i.vat_rate / 100), case when r.restock then -i.qty * i.unit_cost / (1 + i.vat_rate / 100) else 0 end
              from returns r join return_items i on i.return_id = r.id join sales s on s.id = r.sale_id where r.store_id = any(:stores) and %s
            ) """.formatted(Range.on("s.sold_at"), Range.on("r.created_at"));

    private Object[] params(UUID storeId, Range r) { return new Object[]{"stores", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz()}; }

    private static List<Db.Row> hide(List<Db.Row> rows) {
        if (!Ctx.can(Perm.COSTS)) rows.forEach(r -> { r.remove("profit"); r.remove("cost"); r.remove("value"); });
        return rows;
    }

    private Db.Row totals(UUID storeId, Range r) {
        var t = db.one(LINES + "select count(distinct sale_id) as sales, round(coalesce(sum(total), 0), 2) as revenue, round(coalesce(sum(net), 0), 2) as net_revenue,"
                + " round(coalesce(sum(cost), 0), 2) as cost, round(coalesce(sum(net - cost), 0), 2) as profit from lines", params(storeId, r));
        return hide(List.of(t)).getFirst();
    }

    @Access
    @GetMapping("/dashboard")
    public Map<String, Object> dashboard(@RequestParam(required = false) UUID storeId) {
        LocalDate today = Range.today();
        UUID[] stores = Ctx.stores(storeId);
        var out = new LinkedHashMap<String, Object>();
        if (Ctx.can(Perm.REPORTS)) {
            out.put("today", totals(storeId, new Range(today, today)));
            out.put("yesterday", totals(storeId, new Range(today.minusDays(1), today.minusDays(1))));
            out.put("month", totals(storeId, new Range(today.withDayOfMonth(1), today)));
            out.put("allTime", db.one("select count(*) as sales, coalesce(sum(total), 0) - (select coalesce(sum(total), 0) from returns where store_id = any(:s)) as revenue from sales where status = 'completed' and store_id = any(:s)", "s", stores));
            out.put("days", days(storeId, new Range(today.minusDays(13), today), "day"));
            out.put("top", top(storeId, new Range(today.minusDays(6), today), 6));
            if (stores.length > 1) out.put("stores", hide(db.list(LINES + "select st.id, st.name, count(distinct l.sale_id) as sales, coalesce(sum(l.total), 0) as revenue, round(coalesce(sum(l.net - l.cost), 0), 2) as profit"
                    + " from stores st left join lines l on l.store_id = st.id where st.id = any(:stores) group by st.id, st.name order by revenue desc", params(storeId, new Range(today, today)))));
        } else if (Ctx.can(Perm.SELL)) {
            out.put("mine", db.one("select count(*) as sales, coalesce(sum(total), 0) as revenue from sales s where s.status = 'completed' and s.store_id = any(:stores) and s.user_id = :u and " + Range.on("s.sold_at"),
                    "stores", stores, "u", Ctx.user().id(), "from", today, "to", today, "tz", Range.tz()));
        }
        if (Ctx.can(Perm.SHIFTS)) {
            out.put("tills", db.list("""
                    select s.id, r.name as register, st.name as store, u.full_name as opened_by, s.opened_at, s.opening_float
                      + coalesce((select sum(p.amount) from sale_payments p join sales x on x.id = p.sale_id where x.shift_id = s.id and x.status = 'completed' and p.method = 'cash'), 0)
                      + coalesce((select sum(m.amount) from cash_movements m where m.shift_id = s.id), 0) as cash
                    from shifts s join registers r on r.id = s.register_id join stores st on st.id = s.store_id join users u on u.id = s.opened_by
                    where s.closed_at is null and s.store_id = any(:s) order by st.name, r.name""", "s", stores));
            out.put("differences", db.list("""
                    select s.id, s.closed_at, r.name as register, u.full_name as closed_by, s.expected_cash, s.counted_cash, s.difference from shifts s
                    join registers r on r.id = s.register_id join users u on u.id = s.closed_by where s.store_id = any(:s) and s.difference <> 0 and s.closed_at > now() - interval '30 days'
                    order by s.closed_at desc limit 5""", "s", stores));
        }
        if (Ctx.can(Perm.STOCK_VIEW)) {
            out.put("lowStock", db.list("""
                    select p.id, p.name, p.unit, p.min_stock, st.name as store, coalesce(s.qty, 0) as qty from products p cross join stores st
                    left join stock s on s.product_id = p.id and s.store_id = st.id
                    where p.active and st.id = any(:s) and p.min_stock > 0 and coalesce(s.qty, 0) <= p.min_stock order by coalesce(s.qty, 0) / p.min_stock, p.name limit 50""", "s", stores));
            int alert = ((Number) db.one("select expiry_alert_days from businesses").get("expiryAlertDays")).intValue();
            out.put("expiring", db.list(StockController.EXPIRY_SQL, "stores", stores, "until", today.plusDays(alert)));
        }
        if (Ctx.can(Perm.SUPPLY_PAY))
            out.put("supplierDebt", db.one("select coalesce(sum(total - paid), 0) as total, coalesce(sum(total - paid) filter (where due_date < :d), 0) as overdue from purchases where store_id = any(:s)", "s", stores, "d", today));
        if (Ctx.can(Perm.CUSTOMERS)) out.put("customerDebt", db.one("select coalesce(sum(amount), 0) as total from customer_ledger"));
        if (Ctx.can(Perm.AUDIT))
            out.put("activity", db.list("select id, user_name, action, summary, created_at from audit_log where store_id is null or store_id = any(:s) order by id desc limit 8", "s", stores));
        return out;
    }

    /** Numrat për njoftimin në meny: sa produkte janë afër përfundimit ose skadencës. I lehtë, se aplikacioni e pyet shpesh. */
    @Access(Perm.STOCK_VIEW)
    @GetMapping("/alerts")
    public Map<String, Object> alerts(@RequestParam(required = false) UUID storeId) {
        UUID[] stores = Ctx.stores(storeId);
        int days = ((Number) db.one("select expiry_alert_days from businesses").get("expiryAlertDays")).intValue();
        return Map.of("low", db.one("""
                        select count(*) as n from products p cross join stores st left join stock s on s.product_id = p.id and s.store_id = st.id
                        where p.active and st.id = any(:s) and p.min_stock > 0 and coalesce(s.qty, 0) <= p.min_stock""", "s", stores).get("n"),
                "expiring", db.list(StockController.EXPIRY_SQL, "stores", stores, "until", Range.today().plusDays(days)).size());
    }

    private List<Db.Row> days(UUID storeId, Range r, String group) {
        String step = switch (group) { case "week" -> "week"; case "month" -> "month"; default -> "day"; };
        return hide(db.list(LINES + ", d as (select distinct date_trunc('" + step + "', x)::date as day from generate_series(:from::date, :to::date, interval '1 day') x)"
                + " select d.day, count(distinct l.sale_id) as sales, coalesce(sum(l.total), 0) as revenue, round(coalesce(sum(l.net - l.cost), 0), 2) as profit"
                + " from d left join lines l on date_trunc('" + step + "', l.at at time zone :tz)::date = d.day group by d.day order by d.day", params(storeId, r)));
    }

    private List<Db.Row> top(UUID storeId, Range r, int limit) {
        return hide(db.list(LINES + "select p.id, p.name, p.unit, sum(l.qty) as qty, sum(l.total) as revenue, round(sum(l.net - l.cost), 2) as profit from lines l join products p on p.id = l.product_id"
                + " group by p.id, p.name, p.unit having sum(l.qty) > 0 order by revenue desc limit " + limit, params(storeId, r)));
    }

    @Access(Perm.REPORTS)
    @GetMapping("/reports/sales")
    public Map<String, Object> sales(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to, @RequestParam(defaultValue = "day") String group) {
        Range r = Range.of(from, to);
        Object[] p = params(storeId, r);
        var out = new LinkedHashMap<String, Object>();
        out.put("totals", totals(storeId, r));
        out.put("series", days(storeId, r, group));
        out.put("top", top(storeId, r, 50));
        out.put("categories", hide(db.list(LINES + "select coalesce(c.name, 'Pa kategori') as name, sum(l.total) as revenue, round(sum(l.net - l.cost), 2) as profit from lines l join products p on p.id = l.product_id left join categories c on c.id = p.category_id group by 1 order by revenue desc", p)));
        out.put("cashiers", db.list(LINES + "select u.id, u.full_name as name, count(distinct l.sale_id) as sales, sum(l.total) as revenue from lines l join users u on u.id = l.user_id group by u.id, u.full_name order by revenue desc", p));
        out.put("hours", db.list(LINES + "select h as hour, count(distinct l.sale_id) as sales, coalesce(sum(l.total), 0) as revenue from generate_series(0, 23) h left join lines l on l.sale_id is not null and extract(hour from l.at at time zone :tz) = h group by h order by h", p));
        out.put("payments", db.list("select p.method, sum(p.amount) as amount from sale_payments p join sales s on s.id = p.sale_id where s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at") + " group by p.method order by amount desc", p));
        return out;
    }

    /** Stoku që nuk lëviz: para të bllokuara në rafte. */
    @Access(Perm.REPORTS)
    @GetMapping("/reports/dead-stock")
    public List<Db.Row> deadStock(@RequestParam(required = false) UUID storeId, @RequestParam(defaultValue = "30") int days) {
        return hide(db.list("""
                select p.id, p.name, p.unit, st.name as store, s.qty, round(s.qty * p.cost_price, 2) as value, m.last_sale from stock s
                join products p on p.id = s.product_id join stores st on st.id = s.store_id
                left join lateral (select max(created_at) as last_sale from stock_movements x where x.store_id = s.store_id and x.product_id = s.product_id and x.type = 'sale') m on true
                where s.store_id = any(:s) and p.active and s.qty > 0 and p.created_at < now() - make_interval(days => :d) and (m.last_sale is null or m.last_sale < now() - make_interval(days => :d))
                order by s.qty * p.cost_price desc limit 300""", "s", Ctx.stores(storeId), "d", Math.clamp(days, 1, 365)));
    }

    @Access(Perm.REPORTS)
    @GetMapping("/reports/finance")
    public Map<String, Object> finance(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to) {
        Ctx.require(Perm.COSTS);
        Range r = Range.of(from, to);
        Object[] p = params(storeId, r);
        var t = totals(storeId, r);
        var out = new LinkedHashMap<String, Object>(t);
        out.put("vat", t.num("revenue").subtract(t.num("netRevenue")));
        var expenses = db.list("select category, sum(amount) as amount from expenses where store_id = any(:stores) and deleted_at is null and spent_on between :from and :to group by category order by amount desc", p);
        out.put("expenses", expenses);
        var total = expenses.stream().map(e -> e.num("amount")).reduce(Money.ZERO, java.math.BigDecimal::add);
        out.put("expensesTotal", total);
        var losses = db.one("select round(coalesce(-sum(m.qty * m.unit_cost / (1 + case when b.vat_registered then p.vat_rate else 0 end / 100)), 0), 2) as v from stock_movements m join products p on p.id = m.product_id cross join businesses b"
                + " where m.type in ('waste', 'adjust', 'inventory') and m.store_id = any(:stores) and " + Range.on("m.created_at"), p).num("v");
        out.put("losses", losses);
        out.put("netProfit", t.num("profit").subtract(total).subtract(losses));
        out.put("purchases", db.one("select coalesce(sum(total), 0) as total, count(*) as count from purchases where store_id = any(:stores) and invoice_date between :from and :to", p));
        out.put("stockValue", db.one("select round(coalesce(sum(greatest(s.qty, 0) * p.cost_price), 0), 2) as cost, round(coalesce(sum(greatest(s.qty, 0) * p.sale_price), 0), 2) as retail from stock s join products p on p.id = s.product_id where p.active and s.store_id = any(:stores)", "stores", Ctx.stores(storeId)));
        out.put("supplierDebt", db.one("select coalesce(sum(total - paid), 0) as v from purchases where store_id = any(:stores)", "stores", Ctx.stores(storeId)).num("v"));
        out.put("customerDebt", db.one("select coalesce(sum(amount), 0) as v from customer_ledger").num("v"));
        return out;
    }

    /** Raporti përfundimtar ditor: të gjitha arkat e një dite bashkë. */
    @Access(Perm.SHIFTS)
    @GetMapping("/reports/day")
    public Map<String, Object> day(@RequestParam UUID storeId, @RequestParam(required = false) LocalDate date) {
        LocalDate d = date == null ? Range.today() : date;
        Object[] p = params(storeId, new Range(d, d));
        var out = new LinkedHashMap<String, Object>();
        out.put("date", d);
        out.put("totals", db.one("select count(*) filter (where status = 'completed') as sales, coalesce(sum(total) filter (where status = 'completed'), 0) as total, coalesce(sum(discount) filter (where status = 'completed'), 0) as discount,"
                + " coalesce(sum(vat_total) filter (where status = 'completed'), 0) as vat, count(*) filter (where status = 'voided') as voids, coalesce(sum(total) filter (where status = 'voided'), 0) as voided,"
                + " coalesce((select sum(i.qty) from sale_items i join sales s on s.id = i.sale_id where s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at") + "), 0) as items"
                + " from sales where store_id = any(:stores) and " + Range.on("sold_at"), p));
        out.put("payments", db.list("select p.method, sum(p.amount) as amount from sale_payments p join sales s on s.id = p.sale_id where s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at") + " group by p.method order by p.method", p));
        out.put("cashiers", db.list("select u.full_name as name, count(*) as sales, sum(s.total) as total from sales s join users u on u.id = s.user_id where s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at") + " group by u.id, u.full_name order by total desc", p));
        out.put("returns", db.list("select r.method, count(*) as count, sum(r.total) as total from returns r where r.store_id = any(:stores) and " + Range.on("r.created_at") + " group by r.method", p));
        out.put("expenses", db.list("select category, method, sum(amount) as amount from expenses where store_id = any(:stores) and deleted_at is null and spent_on between :from and :to group by category, method order by amount desc", p));
        out.put("shifts", db.list("select s.id, r.name as register, s.opened_at, s.closed_at, s.opening_float, s.expected_cash, s.counted_cash, s.difference, u.full_name as opened_by from shifts s join registers r on r.id = s.register_id join users u on u.id = s.opened_by where s.store_id = any(:stores) and " + Range.on("s.opened_at") + " order by s.opened_at", p));
        return out;
    }

    @Access(Perm.AUDIT)
    @GetMapping("/audit")
    public List<Db.Row> audit(@RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to, @RequestParam(required = false) UUID userId, @RequestParam(defaultValue = "") String type) {
        Range r = Range.of(from, to);
        return db.list("select a.id, a.user_name, a.action, a.summary, a.created_at, s.name as store from audit_log a left join stores s on s.id = a.store_id where (a.store_id is null or a.store_id = any(:s))"
                        + " and (:u::uuid is null or a.user_id = :u::uuid) and (:t = '' or a.action like :t || '.%') and " + Range.on("a.created_at") + " order by a.id desc limit 1000",
                "s", Ctx.stores(null), "u", userId, "t", type, "from", r.from(), "to", r.to(), "tz", Range.tz());
    }
}
