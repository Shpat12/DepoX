package com.marketetos.finance;

import com.marketetos.core.*;
import org.springframework.stereotype.Component;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

/** Llogaritjet që i japin pronarit përgjigje, jo vetëm shifra: paratë e javës, kujdesi i punëtorëve, çka gjeti programi. */
@Component
class Insights {
    private final Db db;

    Insights(Db db) { this.db = db; }

    /** Arkat e hapura me paratë që duhet të kenë tani. */
    List<Db.Row> tills(UUID[] stores) {
        return db.list("""
                select s.id, r.name as register, st.name as store, u.full_name as opened_by, s.opened_at, s.opening_float
                  + coalesce((select sum(p.amount) from sale_payments p join sales x on x.id = p.sale_id where x.shift_id = s.id and x.status = 'completed' and p.method = 'cash'), 0)
                  + coalesce((select sum(m.amount) from cash_movements m where m.shift_id = s.id), 0) as cash
                from shifts s join registers r on r.id = s.register_id join stores st on st.id = s.store_id join users u on u.id = s.opened_by
                where s.closed_at is null and s.store_id = any(:s) order by st.name, r.name""", "s", stores);
    }

    /** Çka duhet paguar brenda 7 ditësh, bashkë me vonesat. Secili sheh vetëm pjesën për të cilën ka të drejtë. */
    Map<String, Object> week(UUID[] stores) {
        LocalDate today = Range.today(), until = today.plusDays(7);
        var rows = new ArrayList<Db.Row>();
        if (Ctx.can(Perm.SUPPLY_PAY))
            rows.addAll(db.list("select 'supplier' as kind, s.id, s.name, sum(p.total - p.paid) as amount, min(p.due_date) as due, count(*) as bills from purchases p join suppliers s on s.id = p.supplier_id"
                    + " where p.store_id = any(:s) and p.due_date <= :u and p.paid < p.total group by s.id, s.name", "s", stores, "u", until));
        if (Ctx.can(Perm.EXPENSES))
            rows.addAll(db.list("select 'expense' as kind, id, store_id, category as name, note, amount, due, month from (" + ExpenseController.DUE + ") x", "stores", stores, "until", until));
        rows.sort(Comparator.comparing((Db.Row r) -> (LocalDate) r.get("due")).thenComparing(r -> r.str("name")));
        rows.forEach(r -> r.put("late", ((LocalDate) r.get("due")).isBefore(today)));
        var out = new LinkedHashMap<String, Object>();
        out.put("rows", rows);
        out.put("total", rows.stream().map(r -> r.num("amount")).reduce(Money.ZERO, BigDecimal::add));
        // Borxhi pa afat nuk i takon asnjë jave: tregohet veç.
        if (Ctx.can(Perm.SUPPLY_PAY)) out.put("undated", db.one("select coalesce(sum(total - paid), 0) as v from purchases where store_id = any(:s) and due_date is null", "s", stores).num("v"));
        if (Ctx.can(Perm.SHIFTS)) out.put("cash", tills(stores).stream().map(t -> t.num("cash")).reduce(Money.ZERO, BigDecimal::add));
        return out;
    }

    private static final String OF_USER = """
            with s as (select user_id, count(*) as sales, sum(total) as revenue, count(*) filter (where discount > 0) as discounts, sum(discount) as discounted from sales
                where status = 'completed' and store_id = any(:stores) and %s group by 1),
              v as (select voided_by as user_id, count(*) as voids, sum(total) as voided from sales where status = 'voided' and store_id = any(:stores) and %s group by 1),
              r as (select user_id, count(*) as returns, sum(total) as returned from returns where store_id = any(:stores) and %s group by 1),
              d as (select closed_by as user_id, count(*) as closed, count(*) filter (where difference <> 0) as wrong, coalesce(sum(difference) filter (where difference < 0), 0) as short, coalesce(sum(difference) filter (where difference > 0), 0) as over
                from shifts where closed_at is not null and store_id = any(:stores) and %s group by 1),
              w as (select user_id, count(*) as wastes, sum(-qty * unit_cost) as wasted from stock_movements where type = 'waste' and store_id = any(:stores) and %s group by 1)
            """.formatted(Range.on("sold_at"), Range.on("voided_at"), Range.on("created_at"), Range.on("closed_at"), Range.on("created_at"));

    /** Sa shpesh ndodh te secili: anulimet, kthimet, zbritjet, diferencat e arkës dhe malli i hequr. */
    List<Db.Row> care(UUID storeId, Range r) {
        var rows = db.list(OF_USER + """
                select u.id, u.full_name as name, u.active, coalesce(s.sales, 0) as sales, coalesce(s.revenue, 0) as revenue, coalesce(s.discounts, 0) as discounts, coalesce(s.discounted, 0) as discounted,
                  coalesce(v.voids, 0) as voids, coalesce(v.voided, 0) as voided, coalesce(r.returns, 0) as returns, coalesce(r.returned, 0) as returned,
                  coalesce(d.closed, 0) as closed, coalesce(d.wrong, 0) as wrong, coalesce(d.short, 0) as short, coalesce(d.over, 0) as over, coalesce(w.wastes, 0) as wastes, round(coalesce(w.wasted, 0), 2) as wasted
                from users u left join s on s.user_id = u.id left join v on v.user_id = u.id left join r on r.user_id = u.id left join d on d.user_id = u.id left join w on w.user_id = u.id
                where coalesce(s.sales, v.voids, r.returns, d.closed, w.wastes) is not null order by revenue desc, u.full_name""", params(storeId, r));
        if (!Ctx.can(Perm.COSTS)) rows.forEach(x -> x.remove("wasted"));
        return rows;
    }

    /** Veprimet e një punëtori që ia vlen të shihen, më të rejat të parat. */
    List<Db.Row> careOf(UUID user, UUID storeId, Range r) {
        var p = new ArrayList<Object>(List.of(params(storeId, r)));
        p.addAll(List.of("u", user));
        return db.list("select * from ("
                + "select 'void' as kind, voided_at as at, 'Shitja #' || number as what, void_reason as why, total as amount from sales where status = 'voided' and voided_by = :u and store_id = any(:stores) and " + Range.on("voided_at")
                + " union all select 'return', t.created_at, 'Shitja #' || s.number, t.reason, t.total from returns t join sales s on s.id = t.sale_id where t.user_id = :u and t.store_id = any(:stores) and " + Range.on("t.created_at")
                + " union all select 'discount', sold_at, 'Shitja #' || number, null, discount from sales where status = 'completed' and discount > 0 and user_id = :u and store_id = any(:stores) and " + Range.on("sold_at")
                + " union all select 'till', h.closed_at, g.name, h.note, h.difference from shifts h join registers g on g.id = h.register_id where h.closed_by = :u and h.difference <> 0 and h.store_id = any(:stores) and " + Range.on("h.closed_at")
                + " union all select 'waste', m.created_at, p.name || ', ' || trim_scale(-m.qty) || ' ' || p.unit, m.note, " + (Ctx.can(Perm.COSTS) ? "round(-m.qty * m.unit_cost, 2)" : "null::numeric") + " from stock_movements m join products p on p.id = m.product_id where m.type = 'waste' and m.user_id = :u and m.store_id = any(:stores) and " + Range.on("m.created_at")
                + ") x order by at desc limit 300", p.toArray());
    }

    /** Paratë që u kthyen ose u gjetën këtë muaj me punën e programit. Vetëm çka është shënuar vërtet, pa hamendje. */
    Map<String, Object> saved(UUID storeId, Range r) {
        Object[] p = params(storeId, r);
        var out = new LinkedHashMap<String, Object>();
        // Pagesat e borxhit nuk i takojnë një pike; pas kujtesës = brenda 14 ditësh.
        out.put("collected", db.one("select coalesce(-sum(l.amount), 0) as total, count(*) as count, coalesce(-sum(l.amount) filter (where c.reminded_at <= l.created_at and c.reminded_at > l.created_at - interval '14 days'), 0) as reminded"
                + " from customer_ledger l join customers c on c.id = l.customer_id where l.type = 'payment' and " + Range.on("l.created_at"), "from", r.from(), "to", r.to(), "tz", Range.tz()));
        out.put("returned", db.one("select coalesce(sum(total), 0) as total, count(*) as count from supplier_returns where store_id = any(:stores) and " + Range.on("created_at"), p));
        out.put("missing", db.one("select coalesce(round(sum(-m.qty * m.unit_cost) filter (where m.qty < 0), 2), 0) as total, count(distinct m.product_id) filter (where m.qty < 0) as count, count(distinct m.product_id) as counted"
                + " from stock_movements m where m.type = 'inventory' and m.store_id = any(:stores) and " + Range.on("m.created_at"), p));
        return out;
    }

    private static Object[] params(UUID storeId, Range r) { return new Object[]{"stores", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz()}; }
}
