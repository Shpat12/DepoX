package com.marketetos.finance;

import com.marketetos.core.*;
import com.marketetos.invoices.InvoiceService;
import com.marketetos.stock.StockController;
import jakarta.validation.constraints.*;
import org.springframework.http.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api")
@Transactional
public class ReportController {
    private final Db db;
    private final Audit audit;
    private final AuditSealer sealer;
    private final Insights insights;
    private final Edi edi;
    private final InvoiceService invoices;

    public ReportController(Db db, Audit audit, AuditSealer sealer, Insights insights, Edi edi, InvoiceService invoices) {
        this.invoices = invoices;
        this.insights = insights;
        this.edi = edi;
        this.sealer = sealer;
        this.db = db;
        this.audit = audit;
    }

    /**
     * Çdo rresht i shitur (+) dhe i kthyer (-). Fitimi llogaritet pa TVSH; kur malli i kthyer nuk futet në stok
     * (i dëmtuar), kostoja e tij mbetet shpenzim. TVSH-ja dhe kostoja janë ruajtur në cent të plotë që në shitje,
     * prandaj ditët, muajt, kategoritë dhe totali mblidhen gjithmonë saktësisht.
     */
    private static final String LINES = """
            with lines as (
              select s.store_id, s.id as sale_id, s.user_id, s.sold_at as at, i.product_id, i.qty, i.total, i.vat_rate, i.vat, i.total - i.vat as net, i.cost, s.doc
              from sales s join sale_items i on i.sale_id = s.id where s.status = 'completed' and s.store_id = any(:stores) and %s
              union all
              select r.store_id, null, s.user_id, r.created_at, i.product_id, -i.qty, -i.total, i.vat_rate, -i.vat, i.vat - i.total, case when r.restock then -i.cost else 0 end, s.doc
              from returns r join return_items i on i.return_id = r.id join sales s on s.id = r.sale_id where r.store_id = any(:stores) and %s
            ) """.formatted(Range.on("s.sold_at"), Range.on("r.created_at"));

    private Object[] params(UUID storeId, Range r) { return new Object[]{"stores", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz()}; }

    private static List<Db.Row> hide(List<Db.Row> rows) {
        if (!Ctx.can(Perm.COSTS)) rows.forEach(r -> { r.remove("profit"); r.remove("cost"); r.remove("value"); });
        return rows;
    }

    private Db.Row totals(UUID storeId, Range r) {
        var t = db.one(LINES + "select count(distinct sale_id) as sales, coalesce(sum(total), 0) as revenue, coalesce(sum(vat), 0) as vat, coalesce(sum(net), 0) as net_revenue,"
                + " coalesce(sum(cost), 0) as cost, coalesce(sum(net - cost), 0) as profit from lines", params(storeId, r));
        return hide(List.of(t)).getFirst();
    }

    /** Shitjet nga dita e parë. */
    private Db.Row allTime(UUID[] stores) {
        return db.one("select count(*) as sales, coalesce(sum(total), 0) - (select coalesce(sum(total), 0) from returns where store_id = any(:s)) as revenue from sales where status = 'completed' and store_id = any(:s)", "s", stores);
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
            out.put("allTime", allTime(stores));
            out.put("days", days(storeId, new Range(today.minusDays(13), today), "day"));
            out.put("top", top(storeId, new Range(today.minusDays(6), today), 6));
            if (stores.length > 1) out.put("stores", hide(db.list(LINES + "select st.id, st.name, count(distinct l.sale_id) as sales, coalesce(sum(l.total), 0) as revenue, coalesce(sum(l.net - l.cost), 0) as profit"
                    + " from stores st left join lines l on l.store_id = st.id where st.id = any(:stores) group by st.id, st.name order by revenue desc", params(storeId, new Range(today, today)))));
        } else if (Ctx.can(Perm.SELL)) {
            out.put("mine", db.one("select count(*) as sales, coalesce(sum(total), 0) as revenue from sales s where s.status = 'completed' and s.store_id = any(:stores) and s.user_id = :u and " + Range.on("s.sold_at"),
                    "stores", stores, "u", Ctx.user().id(), "from", today, "to", today, "tz", Range.tz()));
        }
        if (Ctx.can(Perm.SHIFTS)) {
            out.put("tills", insights.tills(stores));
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
            // Pa ato që janë porositur tashmë: puna e kryer nuk kërkohet dy herë.
            out.put("toOrder", db.one("""
                    with x as (
                      select p.name, min(coalesce(s.qty, 0) / p.min_stock) as rest from products p cross join stores st
                      left join stock s on s.product_id = p.id and s.store_id = st.id
                      left join (select o.store_id, i.product_id, sum(i.qty) as qty from purchase_order_items i join purchase_orders o on o.id = i.order_id where o.status = 'ordered' group by 1, 2) o on o.product_id = p.id and o.store_id = st.id
                      where p.active and st.id = any(:s) and p.min_stock > 0 and coalesce(s.qty, 0) + coalesce(o.qty, 0) <= p.min_stock group by p.id, p.name)
                    select (select count(*) from x) as count, array(select name from x order by rest, name limit 3) as names""", "s", stores));
            int alert = ((Number) db.one("select expiry_alert_days from businesses").get("expiryAlertDays")).intValue();
            out.put("expiring", StockController.expiring(db, stores, alert));
            // Pesë produktet e ditës janë të një pike.
            if (Ctx.can(Perm.STOCK) && stores.length == 1) out.put("count", StockController.today(db, stores[0]));
        }
        if (Ctx.can(Perm.SUPPLY_PAY))
            out.put("supplierDebt", db.one("select coalesce(sum(total - paid), 0) as total, coalesce(sum(total - paid) filter (where due_date < :d), 0) as overdue from purchases where store_id = any(:s)", "s", stores, "d", today));
        if (Ctx.can(Perm.SUPPLY_PAY))
            out.put("late", db.list("select s.id, s.name, sum(p.total - p.paid) as amount, min(p.due_date) as since from purchases p join suppliers s on s.id = p.supplier_id"
                    + " where p.store_id = any(:s) and p.due_date < :d and p.paid < p.total group by s.id, s.name order by since, s.name limit 20", "s", stores, "d", today));
        if (Ctx.can(Perm.SUPPLY_PAY) || Ctx.can(Perm.EXPENSES)) out.put("week", insights.week(stores));
        if (Ctx.can(Perm.CUSTOMERS)) {
            out.put("customerDebt", db.one("select coalesce(sum(amount), 0) as total from customer_ledger"));
            out.put("invoices", invoices.home());
        }
        if (Ctx.can(Perm.AUDIT))
            out.put("activity", audit.open(db.list("select id, user_name, action, summary, created_at from audit_log where (store_id is null or store_id = any(:s)) and action not in ('staff.login', 'staff.logout') order by id desc limit 8", "s", stores)));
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
        String step = switch (group) { case "week" -> "week"; case "month" -> "month"; case "year" -> "year"; default -> "day"; };
        return hide(db.list(LINES + ", d as (select distinct date_trunc('" + step + "', x)::date as day from generate_series(:from::date, :to::date, interval '1 day') x),"
                + " a as (select date_trunc('" + step + "', at at time zone :tz)::date as day, count(distinct sale_id) as sales, sum(total) as revenue, sum(net - cost) as profit from lines group by 1)"
                + " select d.day, coalesce(a.sales, 0) as sales, coalesce(a.revenue, 0) as revenue, coalesce(a.profit, 0) as profit from d left join a on a.day = d.day order by d.day", params(storeId, r)));
    }

    private List<Db.Row> top(UUID storeId, Range r, int limit) {
        return hide(db.list(LINES + "select p.id, p.name, p.unit, sum(l.qty) as qty, sum(l.total) as revenue, sum(l.net - l.cost) as profit from lines l join products p on p.id = l.product_id"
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
        // E njëjta periudhë një vit më parë, për krahasim.
        Range before = new Range(from.minusYears(1), to.minusYears(1));
        out.put("lastYear", totals(storeId, before));
        out.put("top", top(storeId, r, 50));
        out.put("allTime", allTime(Ctx.stores(storeId)));
        out.put("categories", hide(db.list(LINES + "select coalesce(c.name, 'Pa kategori') as name, sum(l.total) as revenue, sum(l.net - l.cost) as profit from lines l join products p on p.id = l.product_id left join categories c on c.id = p.category_id group by 1 order by revenue desc", p)));
        out.put("cashiers", db.list(LINES + "select u.id, u.full_name as name, count(distinct l.sale_id) as sales, sum(l.total) as revenue from lines l join users u on u.id = l.user_id group by u.id, u.full_name order by revenue desc", p));
        out.put("hours", db.list(LINES + ", a as (select extract(hour from at at time zone :tz)::int as h, count(distinct sale_id) as sales, sum(total) as revenue from lines where sale_id is not null group by 1)"
                + " select h as hour, coalesce(a.sales, 0) as sales, coalesce(a.revenue, 0) as revenue from generate_series(0, 23) h left join a using (h) order by h", p));
        out.put("payments", db.list("select p.method, sum(p.amount) as amount from sale_payments p join sales s on s.id = p.sale_id where s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at") + " group by p.method order by amount desc", p));
        return out;
    }

    /** Humbjet e mallit pa TVSH: dëmtime, korrigjime dhe diferenca inventari. */
    static final String LOSSES = """
            select m.store_id, m.created_at as at, round(-m.qty * m.unit_cost * 100 / (100 + case when b.vat_registered then p.vat_rate else 0 end), 2) as amount
            from stock_movements m join products p on p.id = m.product_id cross join businesses b
            where m.type in ('waste', 'adjust', 'inventory') and m.store_id = any(:stores) and """ + Range.on("m.created_at");

    /** Viti muaj pas muaji, me vitin e kaluar përkrah. */
    @Access(Perm.REPORTS)
    @GetMapping("/reports/year")
    public Map<String, Object> year(@RequestParam(required = false) UUID storeId, @RequestParam @Min(2000) @Max(2100) int year) {
        Range r = new Range(LocalDate.of(year - 1, 1, 1), LocalDate.of(year, 12, 31));
        Object[] p = params(storeId, r);
        boolean costs = Ctx.can(Perm.COSTS);
        String zero = "revenue|vat|netRevenue|cost|profit|expenses|losses|netProfit|lastRevenue|lastNetProfit";
        var months = new ArrayList<Map<String, Object>>();
        for (int m = 1; m <= 12; m++) {
            var row = new LinkedHashMap<String, Object>(Map.of("month", m, "sales", 0L));
            for (String k : zero.split("\\|")) row.put(k, Money.ZERO);
            months.add(row);
        }
        String month = "extract(year from %1$s)::int as y, extract(month from %1$s)::int as m";
        var sold = db.list(LINES + "select " + month.formatted("(at at time zone :tz)") + ", count(distinct sale_id) as sales, sum(total) as revenue, sum(vat) as vat, sum(net) as net, sum(cost) as cost from lines group by 1, 2", p);
        for (var s : sold) {
            var row = months.get((int) s.lng("m") - 1);
            var profit = s.num("net").subtract(s.num("cost"));
            if (s.lng("y") < year) {
                row.put("lastRevenue", s.num("revenue"));
                add(row, "lastNetProfit", profit);
                continue;
            }
            row.put("sales", s.get("sales"));
            row.put("revenue", s.num("revenue"));
            row.put("vat", s.num("vat"));
            row.put("netRevenue", s.num("net"));
            row.put("cost", s.num("cost"));
            row.put("profit", profit);
            add(row, "netProfit", profit);
        }
        if (costs) {
            minus(months, year, "expenses", db.list("select " + month.formatted("spent_on") + ", sum(amount) as amount from expenses where store_id = any(:stores) and deleted_at is null and spent_on between :from and :to group by 1, 2", p));
            minus(months, year, "losses", db.list("select " + month.formatted("(l.at at time zone :tz)") + ", sum(l.amount) as amount from (" + LOSSES + ") l group by 1, 2", p));
        } else months.forEach(m -> m.keySet().removeAll(Set.of("cost", "profit", "expenses", "losses", "netProfit", "lastNetProfit")));
        var total = new LinkedHashMap<String, Object>(Map.of("sales", months.stream().mapToLong(m -> ((Number) m.get("sales")).longValue()).sum()));
        for (String k : zero.split("\\|"))
            if (months.getFirst().containsKey(k)) total.put(k, months.stream().map(m -> (BigDecimal) m.get(k)).reduce(Money.ZERO, BigDecimal::add));
        return Map.of("year", year, "months", months, "total", total);
    }

    private static void add(Map<String, Object> row, String key, BigDecimal v) { row.put(key, ((BigDecimal) row.get(key)).add(v)); }

    private static void minus(List<Map<String, Object>> months, int year, String key, List<Db.Row> rows) {
        for (var x : rows) {
            var row = months.get((int) x.lng("m") - 1);
            if (x.lng("y") == year) add(row, key, x.num("amount"));
            add(row, x.lng("y") == year ? "netProfit" : "lastNetProfit", x.num("amount").negate());
        }
    }

    /** Skedari Excel për kontabilistin: shitjet sipas TVSH-së, blerjet, shpenzimet, arkëtimet dhe pagesat e periudhës. */
    @Access(Perm.REPORTS)
    @GetMapping("/reports/accountant")
    public ResponseEntity<byte[]> accountant(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to) {
        var f = finance(storeId, from, to);
        Range r = Range.of(from, to);
        Object[] p = params(storeId, r);
        var b = db.one("select name, tax_number, address from businesses");
        var x = new Xlsx();
        var sum = x.sheet("Përmbledhje", "Përshkrimi", "Vlera");
        sum.row("Biznesi", b.str("name"));
        sum.row("Numri fiskal (NUI)", b.str("taxNumber"));
        sum.row("Pikat", String.join(", ", db.list("select name from stores where id = any(:s) order by created_at", "s", Ctx.stores(storeId)).stream().map(s -> s.str("name")).toList()));
        sum.row("Nga data", from);
        sum.row("Deri më", to);
        sum.row("Shitjet me TVSH (pa kthimet)", f.get("revenue"));
        for (var v : db.list(LINES + "select vat_rate, sum(total) as total, sum(vat) as vat, sum(net) as net from lines group by vat_rate order by vat_rate", p)) {
            String rate = Money.qty(v.num("vatRate")).replace('.', ',') + "%";
            sum.row("Baza me normën " + rate, v.num("net"));
            sum.row("TVSH " + rate, v.num("vat"));
        }
        sum.row("Shitjet pa TVSH", f.get("netRevenue"));
        sum.row("TVSH gjithsej", f.get("vat"));
        sum.row("Kosto e mallit të shitur (pa TVSH)", f.get("cost"));
        sum.row("Fitimi bruto", f.get("profit"));
        sum.row("Shpenzimet", f.get("expensesTotal"));
        sum.row("Humbje malli", f.get("losses"));
        sum.row("Fitimi neto (para tatimit)", f.get("netProfit"));

        var s = x.sheet("Shitjet", "Data", "Pika", "Norma e TVSH %", "Shitur me TVSH", "Kthyer me TVSH", "Neto me TVSH", "Baza pa TVSH", "TVSH");
        for (var v : db.list(LINES + """
                select (l.at at time zone :tz)::date as day, st.name as store, l.vat_rate, coalesce(sum(l.total) filter (where l.sale_id is not null), 0) as sold,
                  coalesce(-sum(l.total) filter (where l.sale_id is null), 0) as returned, sum(l.total) as total, sum(l.net) as net, sum(l.vat) as vat
                from lines l join stores st on st.id = l.store_id group by 1, 2, 3 order by 1, 2, 3""", p))
            s.row(v.get("day"), v.get("store"), v.get("vatRate"), v.get("sold"), v.get("returned"), v.get("total"), v.get("net"), v.get("vat"));

        var buy = x.sheet("Blerjet", "Data e faturës", "Pika", "Distributori", "Numri fiskal", "Nr. i faturës", "Totali me TVSH", "TVSH e llogaritur*", "Paguar", "Mbetur", "Afati");
        for (var v : db.list("""
                select u.invoice_date, st.name as store, s.name as supplier, s.tax_number, coalesce(nullif(u.invoice_number, ''), '#' || u.number) as no, u.total, u.paid, u.due_date,
                  (select coalesce(sum(round(round(i.qty * i.unit_cost, 2) * p.vat_rate / (100 + p.vat_rate), 2)), 0) from purchase_items i join products p on p.id = i.product_id where i.purchase_id = u.id) as vat
                from purchases u join suppliers s on s.id = u.supplier_id join stores st on st.id = u.store_id
                where not u.opening and u.store_id = any(:stores) and u.invoice_date between :from and :to order by u.invoice_date, u.number""", p))
            buy.row(v.get("invoiceDate"), v.get("store"), v.get("supplier"), v.get("taxNumber"), v.get("no"), v.get("total"), v.get("vat"), v.get("paid"), v.num("total").subtract(v.num("paid")), v.get("dueDate"));
        buy.row();
        buy.row("* Llogaritur nga norma e secilit produkt. Për deklarim përdorni TVSH-në e shkruar në faturë.");

        var e = x.sheet("Shpenzimet", "Data", "Pika", "Lloji", "Shuma", "Mënyra e pagesës", "Shënim");
        for (var v : db.list("select e.spent_on, st.name as store, e.category, e.amount, e.method, case when e.staff_id is null or " + Ctx.can(Perm.PAY) + " then e.note end as note from expenses e join stores st on st.id = e.store_id where e.store_id = any(:stores) and e.deleted_at is null and e.spent_on between :from and :to order by e.spent_on, e.created_at", p))
            e.row(v.get("spentOn"), v.get("store"), v.get("category"), v.get("amount"), METHODS.get(v.str("method")), v.get("note"));

        var in = x.sheet("Arkëtimet", "Data", "Pika", "Shitje cash", "Shitje me kartelë", "Shitje me borxh");
        for (var v : db.list("""
                select (s.sold_at at time zone :tz)::date as day, st.name as store, coalesce(sum(p.amount) filter (where p.method = 'cash'), 0) as cash,
                  coalesce(sum(p.amount) filter (where p.method = 'card'), 0) as card, coalesce(sum(p.amount) filter (where p.method = 'credit'), 0) as credit
                from sales s join sale_payments p on p.sale_id = s.id join stores st on st.id = s.store_id
                where s.status = 'completed' and s.store_id = any(:stores) and """ + Range.on("s.sold_at") + " group by 1, 2 order by 1, 2", p))
            in.row(v.get("day"), v.get("store"), v.get("cash"), v.get("card"), v.get("credit"));

        var pay = x.sheet("Pagesat", "Data", "Pika", "Distributori", "Shuma", "Mënyra e pagesës", "Shënim");
        for (var v : db.list("select (p.paid_at at time zone :tz)::date as day, st.name as store, s.name as supplier, p.amount, p.method, p.note from supplier_payments p join suppliers s on s.id = p.supplier_id join stores st on st.id = p.store_id where p.store_id = any(:stores) and " + Range.on("p.paid_at") + " order by p.paid_at", p))
            pay.row(v.get("day"), v.get("store"), v.get("supplier"), v.get("amount"), METHODS.get(v.str("method")), v.get("note"));
        audit.log("report.export", storeId, null, "Nxori skedarin për kontabilistin, " + from + " deri " + to);
        return ResponseEntity.ok().contentType(MediaType.parseMediaType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")).body(x.bytes());
    }

    private static final Map<String, String> METHODS = Map.of("cash", "Cash", "till", "Cash nga arka", "bank", "Bankë", "card", "Kartelë", "return", "Mall i kthyer");

    /** Çka duhet paguar brenda javës. */
    @Access({Perm.SUPPLY_PAY, Perm.EXPENSES})
    @GetMapping("/reports/week")
    public Map<String, Object> week(@RequestParam(required = false) UUID storeId) { return insights.week(Ctx.stores(storeId)); }

    @Access(Perm.AUDIT)
    @GetMapping("/reports/staff")
    public List<Db.Row> care(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to) { return insights.care(storeId, Range.of(from, to)); }

    @Access(Perm.AUDIT)
    @GetMapping("/reports/staff/{id}")
    public List<Db.Row> careOf(@PathVariable UUID id, @RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to) { return insights.careOf(id, storeId, Range.of(from, to)); }

    @Access(Perm.REPORTS)
    @GetMapping("/reports/saved")
    public Map<String, Object> saved(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate from, @RequestParam LocalDate to) {
        Ctx.require(Perm.COSTS);
        return insights.saved(storeId, Range.of(from, to));
    }

    /** Deklarata është e tërë biznesit: një pikë e vetme do të jepte libër të mangët. */
    private Range ediMonth(LocalDate month) {
        Ctx.require(Perm.COSTS);
        if (db.one("select count(*) as n from stores where active and id <> all(:s)", "s", Ctx.stores(null)).lng("n") > 0) throw ApiException.forbidden("Librat e ATK-së kërkojnë qasje në të gjitha pikat.");
        if (!db.one("select vat_registered from businesses").bool("vatRegistered")) throw ApiException.conflict("Këta libra janë për deklaruesit e TVSH-së. Biznesi është i shënuar pa TVSH te Cilësimet.");
        LocalDate first = month.withDayOfMonth(1);
        return new Range(first, first.plusMonths(1).minusDays(1));
    }

    @Access(Perm.REPORTS)
    @GetMapping("/reports/edi/check")
    public Map<String, Object> ediCheck(@RequestParam LocalDate month) {
        Range r = ediMonth(month);
        Object[] p = params(null, r);
        return Map.of("sales", edi.sales(r, LINES, p).size(), "purchases", edi.purchases(r, p).size(), "problems", edi.problems(r, p));
    }

    @Access(Perm.REPORTS)
    @GetMapping("/reports/edi")
    public ResponseEntity<byte[]> ediBook(@RequestParam LocalDate month, @RequestParam @Pattern(regexp = "sales|purchases") String book) {
        Range r = ediMonth(month);
        boolean sales = book.equals("sales");
        byte[] file = edi.book(sales, sales ? edi.sales(r, LINES, params(null, r)) : edi.purchases(r, params(null, r)), r.to());
        audit.log("report.export", null, null, "Nxori " + (sales ? "Librin e Shitjes" : "Librin e Blerjes") + " për EDI, " + r.from().getMonthValue() + "." + r.from().getYear());
        return ResponseEntity.ok().contentType(MediaType.parseMediaType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")).body(file);
    }

    private static final MediaType XLSX = MediaType.parseMediaType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");

    /**
     * Lista e mallit në stok në fund të një dite, p.sh. 31 dhjetor (ligji 08/L-257, neni 6.5). Llogaritet mbrapsht nga lëvizjet, prandaj del e njëjtë
     * edhe kur kërkohet më vonë. Kostoja është mesatarja e asaj dite: e ruan lëvizja e parë pas pranimit të fundit.
     */
    static final String STOCK_ON = """
            select x.*, round(x.qty * x.cost, 2) as value, round(x.qty * x.cost * 100 / (100 + x.vat_rate), 2) as bare from (
              select st.name as store, p.name, p.unit, p.vat_rate, (select name from categories c where c.id = p.category_id) as category, (select min(barcode) from product_barcodes b where b.product_id = p.id) as barcode,
                s.qty - coalesce(l.moved, 0) as qty,
                case when n.at is null then p.cost_price else coalesce(
                  (select m.unit_cost from stock_movements m where m.store_id = s.store_id and m.product_id = p.id and m.type not in ('purchase', 'supplier_return') and m.unit_cost > 0 and m.created_at >= coalesce(b.at, '-infinity') and m.created_at < n.at order by m.created_at, m.id limit 1),
                  b.unit_cost, p.cost_price) end as cost
              from stock s join products p on p.id = s.product_id join stores st on st.id = s.store_id
              left join lateral (select sum(m.qty) as moved from stock_movements m where m.store_id = s.store_id and m.product_id = p.id and m.created_at >= (:day::date + 1)::timestamp at time zone :tz) l on true
              left join lateral (select m.created_at as at, m.unit_cost from stock_movements m where m.product_id = p.id and m.store_id = s.store_id and m.type = 'purchase' and m.created_at < (:day::date + 1)::timestamp at time zone :tz order by m.created_at desc, m.id desc limit 1) b on true
              left join lateral (select m.created_at as at from stock_movements m where m.product_id = p.id and m.type = 'purchase' and m.created_at >= (:day::date + 1)::timestamp at time zone :tz order by m.created_at limit 1) n on true
              where s.store_id = any(:stores)) x where x.qty <> 0 order by x.store, x.category nulls last, x.name""";

    @Access(Perm.REPORTS)
    @GetMapping("/reports/stock-list")
    public ResponseEntity<byte[]> stockList(@RequestParam(required = false) UUID storeId, @RequestParam LocalDate date) {
        Ctx.require(Perm.COSTS);
        if (date.isAfter(Range.today())) throw ApiException.bad("Zgjidhni një ditë që ka kaluar, ose të sotmen.");
        var rows = db.list(STOCK_ON, "stores", Ctx.stores(storeId), "day", date, "tz", Range.tz());
        var b = db.one("select coalesce(nullif(trim(legal_name), ''), name) as name, tax_number, address from businesses");
        var x = new Xlsx();
        var top = x.sheet("Përmbledhje", "Përshkrimi", "Vlera");
        top.row("Biznesi", b.str("name"));
        top.row("Numri fiskal (NUI)", b.str("taxNumber"));
        top.row("Adresa", b.str("address"));
        top.row("Malli në stok në fund të ditës", date);
        var s = x.sheet("Stoku", "Nr.", "Pika", "Produkti", "Barkodi", "Kategoria", "Njësia", "Sasia", "Kosto për njësi me TVSH", "TVSH %", "Vlera pa TVSH", "Vlera me TVSH");
        var minus = new ArrayList<Db.Row>();
        BigDecimal bare = Money.ZERO, value = Money.ZERO;
        int n = 0;
        for (var r : rows) {
            if (r.num("qty").signum() < 0) {
                minus.add(r);
                continue;
            }
            bare = bare.add(r.num("bare"));
            value = value.add(r.num("value"));
            s.row(++n, r.get("store"), r.get("name"), r.get("barcode"), r.get("category"), r.get("unit"), r.get("qty"), r.get("cost"), r.get("vatRate"), r.get("bare"), r.get("value"));
        }
        s.row();
        s.row(null, null, "Gjithsej", null, null, null, null, null, null, bare, value);
        top.row("Produkte", n);
        top.row("Vlera pa TVSH", bare);
        top.row("Vlera me TVSH", value);
        if (!minus.isEmpty()) {
            top.row("Produkte me stok nën zero, jashtë listës", minus.size());
            var m = x.sheet("Për kontroll", "Pika", "Produkti", "Njësia", "Sasia");
            for (var r : minus) m.row(r.get("store"), r.get("name"), r.get("unit"), r.get("qty"));
        }
        audit.log("report.export", storeId, null, "Nxori listën e stokut më " + date.format(java.time.format.DateTimeFormatter.ofPattern("dd.MM.yyyy")));
        return ResponseEntity.ok().contentType(XLSX).body(x.bytes());
    }

    /** Distributorët nga të cilët u ble mbi 500 € në vit (ligji 08/L-257, neni 1.26.2). */
    @Access(Perm.REPORTS)
    @GetMapping("/reports/big-purchases")
    public ResponseEntity<byte[]> bigPurchases(@RequestParam @Min(2000) @Max(2100) int year) {
        Ctx.require(Perm.COSTS);
        var x = new Xlsx();
        var s = x.sheet("Blerjet mbi 500 € " + year, "Distributori", "Numri fiskal (NUI)", "Numri i TVSH-së", "Fatura", "Blerë me TVSH", "Kthyer me TVSH", "Gjithsej");
        for (var r : db.list("""
                select s.name, s.tax_number, s.vat_number, b.n, b.total, coalesce(k.total, 0) as back, b.total - coalesce(k.total, 0) as net from suppliers s
                join (select supplier_id, count(*) as n, sum(total) as total from purchases where not opening and store_id = any(:s) and invoice_date between :a and :b group by 1) b on b.supplier_id = s.id
                left join (select supplier_id, sum(total) as total from supplier_returns where store_id = any(:s) and (created_at at time zone :tz)::date between :a and :b group by 1) k on k.supplier_id = s.id
                where b.total > 500 order by b.total desc, s.name""", "s", Ctx.stores(null), "a", LocalDate.of(year, 1, 1), "b", LocalDate.of(year, 12, 31), "tz", Range.tz()))
            s.row(r.get("name"), r.get("taxNumber"), r.get("vatNumber"), r.get("n"), r.get("total"), r.get("back"), r.get("net"));
        audit.log("report.export", null, null, "Nxori blerjet mbi 500 € për vitin " + year);
        return ResponseEntity.ok().contentType(XLSX).body(x.bytes());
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
        var expenses = db.list("select category, sum(amount) as amount from expenses where store_id = any(:stores) and deleted_at is null and spent_on between :from and :to group by category order by amount desc", p);
        out.put("expenses", expenses);
        var total = expenses.stream().map(e -> e.num("amount")).reduce(Money.ZERO, BigDecimal::add);
        out.put("expensesTotal", total);
        var losses = db.one("select coalesce(sum(l.amount), 0) as v from (" + LOSSES + ") l", p).num("v");
        out.put("losses", losses);
        out.put("netProfit", t.num("profit").subtract(total).subtract(losses));
        out.put("purchases", db.one("select coalesce(sum(total), 0) as total, count(*) as count from purchases where not opening and store_id = any(:stores) and invoice_date between :from and :to", p));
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
        return audit.open(db.list("select a.id, a.user_name, a.action, a.summary, a.created_at, s.name as store from audit_log a left join stores s on s.id = a.store_id where (a.store_id is null or a.store_id = any(:s))"
                        + " and (:u::uuid is null or a.user_id = :u::uuid) and (:t = '' or a.action like :t || '.%') and " + Range.on("a.created_at") + " order by a.id desc limit 1000",
                "s", Ctx.stores(null), "u", userId, "t", type, "from", r.from(), "to", r.to(), "tz", Range.tz()));
    }

    /** A është historia e plotë dhe e pandryshuar. */
    @Access(Perm.AUDIT)
    @GetMapping("/audit/check")
    public Map<String, Object> check() { return sealer.check(Ctx.user().businessId()); }
}
