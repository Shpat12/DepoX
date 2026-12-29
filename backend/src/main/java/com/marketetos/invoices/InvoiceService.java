package com.marketetos.invoices;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.*;
import java.util.*;

/**
 * Fatura tatimore, nota e kreditit, fletëdërgesa dhe profatura. Numri merret në të njëjtin transaksion me dokumentin, prandaj nuk ka vrima,
 * dhe përmbajtja ruhet siç u lëshua. Neni i ligjit për çdo rregull: docs/FATURA-TATIMORE.md.
 */
@Service
public class InvoiceService {
    /** Mbi këtë shumë bizneset paguajnë mes vete vetëm me bankë ose kartelë (ligji 08/L-257, neni 6.9). */
    public static final BigDecimal CASH_LIMIT = new BigDecimal(300);
    private static final BigDecimal HUNDRED = new BigDecimal(100);

    private final Db db;
    private final Audit audit;
    private final ObjectMapper json;

    public InvoiceService(Db db, Audit audit, ObjectMapper json) {
        this.db = db;
        this.audit = audit;
        this.json = json;
    }

    /** Dita e fundit e ligjshme për faturën e një furnizimi: 14 e muajit tjetër (neni 44.4: «para ditës së 15-të»). */
    public static LocalDate deadline(LocalDate supplied) { return supplied.withDayOfMonth(1).plusMonths(1).plusDays(13); }

    /** Numri i radhës. Rreshti i numëruesit mbetet i kyçur deri në fund të transaksionit. */
    private int next(String kind, int year) {
        return (int) db.one("insert into doc_counters (kind, year, last) values (:k, :y, 1) on conflict (business_id, kind, year) do update set last = doc_counters.last + 1 returning last", "k", kind, "y", year).lng("last");
    }

    public String deliveryNo() {
        int year = Range.today().getYear();
        return "D-%d-%05d".formatted(year, next("delivery", year));
    }

    String proformaNo() {
        int year = Range.today().getYear();
        return "P-%d-%05d".formatted(year, next("proforma", year));
    }

    /* ── Të dhënat e detyrueshme ── */
    private Db.Row seller() {
        return db.one("select coalesce(nullif(trim(legal_name), ''), name) as name, name as brand, tax_number, vat_number, address, phone, vat_registered, bank_name, bank_account, vat_exempt_note from businesses");
    }

    private Db.Row buyer(UUID customer) { return db.one("select id, name, company, tax_number, vat_number, address, phone, email, due_days, active from customers where id = :c", "c", customer); }

    private static boolean blank(String s) { return s == null || s.isBlank(); }

    /** Çka i mungon marketit ose blerësit që fatura të jetë e ligjshme; bosh kur s'mungon asgjë. */
    private static Optional<String> missing(Db.Row s, Db.Row b) {
        var m = new ArrayList<String>();
        if (!TaxNumber.nui(s.str("taxNumber"))) m.add("NUI");
        if (s.bool("vatRegistered") && !TaxNumber.vat(s.str("vatNumber"))) m.add("numri i TVSH-së");
        if (blank(s.str("address"))) m.add("adresa");
        if (!m.isEmpty()) return Optional.of("Te Cilësimet mungon për faturë: " + String.join(", ", m) + ".");
        if (!TaxNumber.nui(b.str("taxNumber"))) m.add("NUI");
        if (blank(b.str("address"))) m.add("adresa");
        return m.isEmpty() ? Optional.empty() : Optional.of("Te «" + b.str("name") + "» mungon: " + String.join(", ", m) + ".");
    }

    public Optional<String> problem(UUID customer) { return missing(seller(), buyer(customer)); }

    /** Afati i pagesës: i zgjedhur në arkë, ose sipas biznesit. */
    public LocalDate due(UUID customer, LocalDate asked, LocalDate day) {
        if (asked != null && (asked.isBefore(day) || asked.isAfter(day.plusDays(365)))) throw ApiException.bad("Afati i pagesës nuk është i saktë.");
        return asked != null ? asked : day.plusDays(buyer(customer).lng("dueDays"));
    }

    /* ── Përmbajtja ── */
    private record Line(String name, String unit, BigDecimal qty, BigDecimal price, BigDecimal discount, BigDecimal rate, BigDecimal vat, BigDecimal total, LocalDate day, String delivery) {
        BigDecimal net() { return total.subtract(vat); }
        Line negate() { return new Line(name, unit, qty.negate(), price, discount.negate(), rate, vat.negate(), total.negate(), day, delivery); }
    }

    private static BigDecimal bare(BigDecimal gross, BigDecimal rate, int scale) { return gross.multiply(HUNDRED).divide(HUNDRED.add(rate), scale, RoundingMode.HALF_UP); }

    private static Line line(Db.Row i, BigDecimal qty, BigDecimal total, BigDecimal vat, BigDecimal discount, LocalDate day, String delivery) {
        BigDecimal rate = i.num("vatRate");
        return new Line(i.str("name"), i.str("unit"), qty, bare(i.num("unitPrice"), rate, 4), bare(discount, rate, 2), rate, vat, total, day, delivery);
    }

    private static Map<String, Object> party(Db.Row p, boolean seller) {
        var m = new LinkedHashMap<String, Object>();
        for (String k : seller ? List.of("name", "brand", "taxNumber", "vatNumber", "address", "phone", "bankName", "bankAccount") : List.of("name", "taxNumber", "vatNumber", "address")) if (p.get(k) instanceof String s && !s.isBlank()) m.put(k, s.trim());
        // Numri i TVSH-së del vetëm kur shitësi është në TVSH.
        if (seller && !p.bool("vatRegistered")) m.remove("vatNumber");
        return m;
    }

    private static Map<String, Object> content(Db.Row seller, Object buyer, List<Line> lines) {
        var out = new LinkedHashMap<String, Object>();
        boolean vat = seller.bool("vatRegistered");
        out.put("vatRegistered", vat);
        out.put("seller", party(seller, true));
        out.put("buyer", buyer);
        var rows = new ArrayList<Map<String, Object>>();
        var rates = new TreeMap<BigDecimal, BigDecimal[]>();
        BigDecimal total = Money.ZERO, tax = Money.ZERO;
        for (Line l : lines) {
            var r = new LinkedHashMap<String, Object>();
            r.put("name", l.name());
            r.put("unit", l.unit());
            r.put("qty", l.qty());
            r.put("price", l.price());
            r.put("discount", l.discount());
            r.put("net", l.net());
            r.put("vatRate", l.rate());
            r.put("vat", l.vat());
            r.put("total", l.total());
            if (l.delivery() != null) {
                r.put("day", l.day().toString());
                r.put("delivery", l.delivery());
            }
            rows.add(r);
            var sum = rates.computeIfAbsent(l.rate().stripTrailingZeros(), k -> new BigDecimal[]{Money.ZERO, Money.ZERO});
            sum[0] = sum[0].add(l.net());
            sum[1] = sum[1].add(l.vat());
            total = total.add(l.total());
            tax = tax.add(l.vat());
        }
        out.put("lines", rows);
        out.put("rates", rates.entrySet().stream().map(e -> Map.of("rate", e.getKey(), "net", e.getValue()[0], "vat", e.getValue()[1])).toList());
        out.put("net", total.subtract(tax));
        out.put("vat", tax);
        out.put("total", total);
        if (vat && rates.keySet().stream().anyMatch(r -> r.signum() == 0)) out.put("exempt", blank(seller.str("vatExemptNote")) ? "Furnizim i liruar nga TVSH-ja sipas Ligjit nr. 05/L-037" : seller.str("vatExemptNote").trim());
        return out;
    }

    private Map<String, Object> save(String kind, UUID store, UUID customer, LocalDate month, UUID reference, UUID sale, UUID returned, LocalDate supplied, LocalDate due, Map<String, Object> doc) {
        LocalDate today = Range.today();
        int year = today.getYear(), seq = next("invoice", year);
        String number = "%d-%05d".formatted(year, seq);
        var full = new LinkedHashMap<String, Object>();
        full.put("kind", kind);
        full.put("number", number);
        full.put("issued", today.toString());
        full.putAll(doc);
        full.put("user", Ctx.user().name());
        UUID id = db.one("""
                insert into invoices (store_id, customer_id, kind, year, seq, number, month, reference, sale_id, return_id, supplied_on, due_date, total, vat_total, doc, user_id)
                values (:s, :c, :k, :y, :q, :n, :m, :r, :sale, :ret, :sup, :due, :t, :v, :d::jsonb, :u) returning id""", "s", store, "c", customer, "k", kind, "y", year, "q", seq, "n", number, "m", month, "r", reference,
                "sale", sale, "ret", returned, "sup", supplied, "due", due, "t", doc.get("total"), "v", doc.get("vat"), "d", json.writeValueAsString(full), "u", Ctx.user().id()).id("id");
        return Map.of("id", id, "number", number, "kind", kind, "total", doc.get("total"));
    }

    /**
     * Fatura për një ose disa shitje të të njëjtit biznes. Malli i kthyer para faturës nuk hyn në të.
     * @param month muaji i faturës përmbledhëse; null kur fatura është për një shitje
     */
    Map<String, Object> issue(UUID customer, List<UUID> sales, LocalDate month, LocalDate asked) {
        var s = seller();
        var b = buyer(customer);
        missing(s, b).ifPresent(m -> { throw ApiException.conflict(m); });
        var items = db.list("""
                select i.name, i.unit, i.qty, i.unit_price, i.discount, i.total, i.vat, i.vat_rate, x.store_id, x.delivery_no, x.due_date, (x.sold_at at time zone :tz)::date as day,
                  coalesce(r.qty, 0) as back, coalesce(r.total, 0) as back_total, coalesce(r.vat, 0) as back_vat
                from sales x join sale_items i on i.sale_id = x.id left join lateral (select sum(qty) as qty, sum(total) as total, sum(vat) as vat from return_items where sale_item_id = i.id) r on true
                where x.id = any(:ids) order by x.sold_at, x.number, i.name, i.id""", "ids", sales.toArray(UUID[]::new), "tz", Range.tz());
        var lines = new ArrayList<Line>();
        for (var i : items) {
            BigDecimal left = i.num("qty").subtract(i.num("back"));
            if (left.signum() == 0) continue;
            BigDecimal discount = i.num("discount").multiply(left).divide(i.num("qty"), 2, RoundingMode.HALF_UP);
            lines.add(line(i, left, i.num("total").subtract(i.num("backTotal")), i.num("vat").subtract(i.num("backVat")), discount, (LocalDate) i.get("day"), month == null ? null : i.str("deliveryNo")));
        }
        if (lines.isEmpty()) throw ApiException.conflict("I gjithë malli është kthyer, prandaj nuk ka çka të faturohet.");
        var doc = content(s, party(b, false), lines);
        LocalDate first = (LocalDate) items.getFirst().get("day"), last = (LocalDate) items.getLast().get("day"), today = Range.today();
        doc.put("supplied", last.toString());
        if (month != null) doc.put("from", first.toString());
        var pays = db.list("select method, sum(amount) as amount from sale_payments where sale_id = any(:ids) group by method order by method", "ids", sales.toArray(UUID[]::new));
        doc.put("payments", pays);
        LocalDate due = pays.stream().noneMatch(p -> p.str("method").equals("credit")) ? null : month != null || items.getFirst().get("dueDate") == null ? due(customer, asked, today) : (LocalDate) items.getFirst().get("dueDate");
        if (due != null) doc.put("due", due.toString());
        var out = save("invoice", items.getFirst().id("storeId"), customer, month, null, null, null, month == null ? last : month, due, doc);
        for (UUID x : sales) db.exec("insert into invoice_sales (invoice_id, sale_id) values (:i, :s)", "i", out.get("id"), "s", x);
        audit.log("invoice.issue", items.getFirst().id("storeId"), (UUID) out.get("id"), "Lëshoi faturën " + out.get("number") + " për " + b.str("name") + " (" + Money.fmt((BigDecimal) doc.get("total")) + ")" + (month == null ? "" : ", fatura e muajit " + month.getMonthValue() + "." + month.getYear()));
        return out;
    }

    /** Pas shitjes: fatura menjëherë, ose shitja mbetet «Pret faturën» kur ka ndodhur pa internet dhe diçka mungon. */
    public void afterSale(UUID sale, UUID customer) {
        if (problem(customer).isEmpty()) issue(customer, List.of(sale), null, null);
    }

    /** Dokumentet e një shitjeje, për përgjigjen te arka. */
    public Map<String, Object> of(UUID sale) {
        var out = new LinkedHashMap<String, Object>();
        db.find("select i.id, i.number, i.total from invoices i join invoice_sales v on v.invoice_id = i.id where v.sale_id = :s", "s", sale).ifPresent(i -> out.put("invoice", i));
        db.find("select delivery_no from sales where id = :s and delivery_no is not null", "s", sale).ifPresent(i -> out.put("deliveryNo", i.str("deliveryNo")));
        return out;
    }

    /** «Faturë korrigjuese, notë krediti» për kthimin ose anulimin e një shitjeje që ka faturë (neni 47; UA 03/2015, neni 34). */
    public void credit(UUID sale, UUID returned, String reason) {
        var first = db.find("select i.id, i.number, i.customer_id, i.doc::text as doc from invoices i join invoice_sales v on v.invoice_id = i.id where v.sale_id = :s", "s", sale);
        if (first.isEmpty()) return;
        LocalDate day = Range.day(Once.at());
        var lines = new ArrayList<Line>();
        for (var i : returned == null ? db.list("select name, unit, unit_price, vat_rate, qty, total, vat, discount from sale_items where sale_id = :s order by name, id", "s", sale)
                : db.list("select i.name, i.unit, i.unit_price, i.vat_rate, r.qty, r.total, r.vat, round(i.discount * r.qty / i.qty, 2) as discount from return_items r join sale_items i on i.id = r.sale_item_id where r.return_id = :r order by i.name, i.id", "r", returned))
            lines.add(line(i, i.num("qty"), i.num("total"), i.num("vat"), i.num("discount"), day, null).negate());
        JsonNode old = json.readTree(first.get().str("doc"));
        var s = seller();
        // Nota ndjek faturën e parë edhe kur marketi ka hyrë ose ka dalë nga TVSH-ja ndërkohë.
        s.put("vatRegistered", old.path("vatRegistered").asBoolean());
        var doc = content(s, old.get("buyer"), lines);
        doc.put("supplied", day.toString());
        doc.put("reference", Map.of("number", first.get().str("number"), "issued", old.get("issued").asString()));
        doc.put("reason", reason);
        var out = save("credit", db.one("select store_id from sales where id = :s", "s", sale).id("storeId"), first.get().id("customerId"), null, first.get().id("id"), sale, returned, day, null, doc);
        audit.log("invoice.credit", null, (UUID) out.get("id"), "Notë krediti " + out.get("number") + " për faturën " + first.get().str("number") + " (" + Money.fmt((BigDecimal) doc.get("total")) + "): " + reason);
    }

    /** Dokumenti i profaturës: i njëjti pamje, por nuk është faturë dhe nuk ka numër fature. */
    Map<String, Object> proforma(UUID customer, String number, LocalDate until, List<Db.Row> items) {
        var lines = new ArrayList<Line>();
        for (var i : items) lines.add(line(i, i.num("qty"), i.num("total"), i.num("vat"), i.num("discount"), null, null));
        var doc = content(seller(), party(buyer(customer), false), lines);
        doc.put("kind", "proforma");
        doc.put("number", number);
        doc.put("issued", Range.today().toString());
        doc.put("until", until.toString());
        doc.put("user", Ctx.user().name());
        return doc;
    }

    /* ── Çka është e papaguar ── */
    /** Sa mbetet nga secila faturë: së pari pagesat për të, pastaj pagesat pa faturë e mbyllin borxhin më të vjetër. */
    private Map<UUID, List<Debt>> debts(UUID customer) {
        var out = new LinkedHashMap<UUID, Map<Object, Debt>>();
        var pool = new HashMap<UUID, BigDecimal>();
        for (var l : db.list("""
                select l.customer_id, l.type, l.amount, l.invoice_id as paid, v.invoice_id, i.number, i.total, x.sale_id from customer_ledger l join customers c on c.id = l.customer_id and c.company
                left join returns r on l.type = 'return' and r.id = l.ref_id
                cross join lateral (select case when l.type in ('sale', 'void') then l.ref_id else r.sale_id end as sale_id) x
                left join invoice_sales v on v.sale_id = x.sale_id left join invoices i on i.id = coalesce(v.invoice_id, l.invoice_id)
                where (:c::uuid is null or l.customer_id = :c::uuid) order by l.created_at, l.id""", "c", customer)) {
            var mine = out.computeIfAbsent(l.id("customerId"), k -> new LinkedHashMap<>());
            boolean pay = l.str("type").equals("payment");
            if (pay && l.id("paid") == null) {
                pool.merge(l.id("customerId"), l.num("amount").negate(), BigDecimal::add);
                continue;
            }
            UUID invoice = pay ? l.id("paid") : l.id("invoiceId");
            Object key = invoice != null ? invoice : l.id("saleId") != null ? l.id("saleId") : "opening";
            var d = mine.computeIfAbsent(key, k -> new Debt(invoice, l.str("number"), l.num("total")));
            d.open = d.open.add(l.num("amount"));
        }
        var result = new LinkedHashMap<UUID, List<Debt>>();
        out.forEach((c, all) -> {
            BigDecimal spare = pool.getOrDefault(c, Money.ZERO);
            // Çka u pagua tepër për një faturë (p.sh. malli u kthye më vonë) mbyll të tjerat.
            for (Debt d : all.values()) if (d.open.signum() < 0) {
                spare = spare.subtract(d.open);
                d.open = Money.ZERO;
            }
            for (Debt d : all.values()) {
                BigDecimal part = spare.min(d.open);
                d.open = d.open.subtract(part);
                spare = spare.subtract(part);
            }
            result.put(c, List.copyOf(all.values()));
        });
        return result;
    }

    private static class Debt {
        final UUID invoice;
        final String number;
        final BigDecimal total;
        BigDecimal open = Money.ZERO;
        Debt(UUID invoice, String number, BigDecimal total) { this.invoice = invoice; this.number = number; this.total = total; }
    }

    private Map<UUID, BigDecimal> open(UUID customer) {
        var out = new HashMap<UUID, BigDecimal>();
        debts(customer).values().forEach(l -> l.forEach(d -> { if (d.invoice != null) out.merge(d.invoice, d.open, BigDecimal::add); }));
        return out;
    }

    /** Faturat dhe notat e një biznesi, me sa mbetet pa u paguar. */
    public List<Db.Row> list(UUID customer) {
        var open = open(customer);
        LocalDate today = Range.today();
        var rows = db.list("select i.id, i.kind, i.number, i.month, i.issued_at, i.supplied_on, i.due_date, i.total, f.number as reference from invoices i left join invoices f on f.id = i.reference where i.customer_id = :c order by i.year desc, i.seq desc limit 500", "c", customer);
        for (var r : rows) {
            BigDecimal left = open.getOrDefault(r.id("id"), Money.ZERO);
            r.put("open", left);
            r.put("late", left.signum() > 0 && r.get("dueDate") instanceof LocalDate d && d.isBefore(today));
        }
        return rows;
    }

    /** Shitjet që presin faturën, sipas biznesit dhe muajit. */
    public List<Db.Row> waiting(UUID customer) {
        var rows = db.list("""
                select c.id, c.name, x.month, count(*) as count, sum(x.total) as total, bool_or(x.doc = 'monthly') as monthly from (
                  select s.customer_id, s.doc, date_trunc('month', s.sold_at at time zone :tz)::date as month, s.total - coalesce((select sum(total) from returns r where r.sale_id = s.id), 0) as total
                  from sales s where s.doc is not null and s.status = 'completed' and s.store_id = any(:st) and (:c::uuid is null or s.customer_id = :c::uuid) and not exists (select from invoice_sales v where v.sale_id = s.id)) x
                join customers c on c.id = x.customer_id where x.total > 0 group by c.id, x.month order by x.month, c.name""", "c", customer, "tz", Range.tz(), "st", Ctx.stores(null));
        LocalDate today = Range.today();
        for (var r : rows) {
            LocalDate month = (LocalDate) r.get("month"), until = deadline(month);
            r.put("until", until);
            r.put("ready", !today.isBefore(month.plusMonths(1).minusDays(1)));
            r.put("late", today.isAfter(until));
            problem(r.id("id")).ifPresent(p -> r.put("problem", p));
        }
        return rows;
    }

    /** Borxhi me faturë i secilit biznes: gjithsej, sa është vonë dhe që kur. */
    public Map<UUID, Map<String, Object>> totals() {
        var open = open(null);
        var out = new HashMap<UUID, Map<String, Object>>();
        LocalDate today = Range.today();
        for (var i : db.list("select id, customer_id, due_date from invoices where kind = 'invoice'")) {
            BigDecimal left = open.getOrDefault(i.id("id"), Money.ZERO);
            if (left.signum() <= 0) continue;
            var t = out.computeIfAbsent(i.id("customerId"), k -> new HashMap<>(Map.of("unpaid", 0, "open", Money.ZERO, "late", Money.ZERO)));
            t.merge("unpaid", 1, (a, b) -> (int) a + (int) b);
            t.merge("open", left, (a, b) -> ((BigDecimal) a).add((BigDecimal) b));
            if (i.get("dueDate") instanceof LocalDate d && d.isBefore(today)) {
                t.merge("late", left, (a, b) -> ((BigDecimal) a).add((BigDecimal) b));
                t.merge("since", d, (a, b) -> ((LocalDate) a).isBefore((LocalDate) b) ? a : b);
            }
        }
        return out;
    }

    /** Për kryefaqen: faturat në vonesë dhe muajt që presin faturën. */
    public Map<String, Object> home() {
        var names = new HashMap<UUID, String>();
        db.list("select id, name from customers where company").forEach(c -> names.put(c.id("id"), c.str("name")));
        var late = new ArrayList<Map<String, Object>>();
        totals().forEach((c, t) -> { if (t.containsKey("since")) late.add(Map.of("id", c, "name", names.getOrDefault(c, ""), "amount", t.get("late"), "since", t.get("since"))); });
        late.sort(Comparator.comparing(x -> (LocalDate) x.get("since")));
        LocalDate today = Range.today();
        // Muaji që vazhdon nuk pret asgjë ende; shitja që nuk mundi të faturohet shihet menjëherë.
        return Map.of("late", late.stream().limit(20).toList(), "waiting", waiting(null).stream().filter(w -> w.bool("ready") || !w.bool("monthly") || ((LocalDate) w.get("month")).isBefore(today.withDayOfMonth(1))).toList());
    }

    /**
     * Pagesa e një biznesi. Mbi 300 € me para në dorë nuk lejohet, as me pjesë. Çka ka ndodhur pa internet nuk ndalet më.
     */
    public void checkPayment(UUID customer, UUID invoice, BigDecimal amount, boolean cash) {
        if (invoice == null && (!cash || !buyer(customer).bool("company"))) return;
        var debts = debts(customer).getOrDefault(customer, List.of());
        if (invoice != null) {
            var d = debts.stream().filter(x -> invoice.equals(x.invoice)).findFirst().orElseThrow(() -> ApiException.notFound("Kjo faturë nuk ka borxh."));
            if (Once.late().isEmpty() && amount.compareTo(d.open) > 0) throw ApiException.bad("Faturës " + d.number + " i kanë mbetur " + Money.fmt(d.open) + ".");
            if (cash) limit(d);
            return;
        }
        if (Once.late().isPresent()) return;
        if (amount.compareTo(CASH_LIMIT) > 0) throw ApiException.conflict("Mbi 300 € bizneset paguajnë vetëm me bankë ose kartelë (ligji 08/L-257, neni 6.9).");
        BigDecimal left = amount;
        for (Debt d : debts) if (left.signum() > 0 && d.open.signum() > 0) {
            if (d.invoice != null) limit(d);
            left = left.subtract(d.open);
        }
    }

    private static void limit(Debt d) {
        if (Once.late().isEmpty() && d.total.compareTo(CASH_LIMIT) > 0) throw ApiException.conflict("Fatura " + d.number + " është " + Money.fmt(d.total) + ". Mbi 300 € bizneset paguajnë vetëm me bankë ose kartelë, edhe kur paguajnë me pjesë.");
    }
}
