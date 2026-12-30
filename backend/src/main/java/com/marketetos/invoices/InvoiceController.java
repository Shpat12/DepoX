package com.marketetos.invoices;

import com.marketetos.auth.MailService;
import com.marketetos.core.*;
import com.marketetos.pos.SaleService;
import com.marketetos.pos.SaleService.Item;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;
import tools.jackson.databind.ObjectMapper;

import java.io.IOException;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

/** Faturat e bizneseve, profaturat dhe biznesi i ri nga arka. */
@RestController
@RequestMapping("/api")
@Transactional
public class InvoiceController {
    private static final int MAILS_A_DAY = 60;
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final InvoiceService invoices;
    private final SaleService sales;
    private final MailService mail;
    private final ObjectMapper json;

    public InvoiceController(Db db, Once once, Audit audit, InvoiceService invoices, SaleService sales, MailService mail, ObjectMapper json) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.invoices = invoices;
        this.sales = sales;
        this.mail = mail;
        this.json = json;
    }

    /* ── Blerësi në arkë ── */
    /** customerId: klienti që ekziston dhe i mungojnë të dhënat; plotësohen vetëm fushat bosh. */
    public record Buyer(@NotNull UUID id, UUID customerId, @NotBlank @Size(max = 120) String name, @NotBlank(message = "shkruani NUI-n") @Size(max = 20) String taxNumber, @Size(max = 20) String vatNumber,
                        @NotBlank(message = "shkruani adresën") @Size(max = 200) String address, @Size(max = 60) String phone) {}

    /**
     * Punëtori e shton biznesin pa dalë nga arka. I njëjti NUI hap biznesin që ekziston, dhe çka është shkruar më parë nuk ndryshohet.
     * Biznesi i shtuar pa të drejtën «Klientët» ka limit borxhi 0: paguan tani, derisa pronari t'i japë limit.
     */
    @Access(Perm.SELL)
    @PostMapping("/pos/buyers")
    public Map<String, Object> buyer(@Valid @RequestBody Buyer in) {
        return once.run(() -> {
            String nui = TaxNumber.nuiOrNull(in.taxNumber()), vat = TaxNumber.vatOrNull(in.vatNumber());
            var known = known(nui);
            if (known.isEmpty() && in.customerId() != null) known = db.find("select id, name from customers where active and id = :i and tax_number is null for no key update", "i", in.customerId());
            if (known.isPresent()) {
                UUID id = known.get().id("id");
                int n = db.exec("""
                        update customers set company = true, tax_number = coalesce(tax_number, :n), vat_number = coalesce(vat_number, :v), address = coalesce(nullif(address, ''), :a), phone = coalesce(nullif(phone, ''), :p)
                        where id = :i and (not company or tax_number is null or vat_number is null and :v::text is not null or coalesce(address, '') = '' or coalesce(phone, '') = '' and :p::text is not null)""",
                        "i", id, "n", nui, "v", vat, "a", in.address().trim(), "p", in.phone() == null || in.phone().isBlank() ? null : in.phone().trim());
                if (n > 0) audit.log("customer.update", null, id, "Plotësoi në arkë të dhënat e biznesit " + known.get().str("name"));
                return Map.of("id", id, "name", known.get().str("name"), "known", true);
            }
            int added = db.exec("insert into customers (id, name, phone, company, tax_number, vat_number, address, credit_limit) values (:i, :n, :p, true, :t, :v, :a, :l) on conflict do nothing", "i", in.id(), "n", in.name().trim(), "p", in.phone(), "t", nui, "v", vat,
                    "a", in.address().trim(), "l", Ctx.can(Perm.CUSTOMERS) ? null : Money.ZERO);
            // Një arkë tjetër e krijoi në të njëjtin çast.
            if (added == 0) return known(nui).map(k -> Map.<String, Object>of("id", k.id("id"), "name", k.str("name"), "known", true)).orElseThrow(() -> ApiException.conflict("Biznesi nuk u ruajt. Provoni përsëri."));
            audit.log("customer.create", null, in.id(), "Biznes i ri nga arka: " + in.name().trim() + ", NUI " + nui);
            return Map.of("id", in.id(), "name", in.name().trim(), "known", false);
        });
    }

    private Optional<Db.Row> known(String nui) { return db.find("select id, name from customers where active and company and tax_number = :n for no key update", "n", nui); }

    /** Çka i duhet arkës për biznesin e zgjedhur: blerja e fundit, profaturat e hapura dhe muaji. */
    @Access(Perm.SELL)
    @GetMapping("/pos/buyers/{id}")
    public Map<String, Object> buyer(@PathVariable UUID id) {
        db.one("select id from customers where id = :i and active", "i", id);
        var out = new LinkedHashMap<String, Object>();
        db.find("select id, sold_at from sales where customer_id = :i and status = 'completed' and store_id = any(:s) order by sold_at desc limit 1", "i", id, "s", Ctx.stores(null))
                .ifPresent(s -> out.put("last", Map.of("soldAt", s.get("soldAt"), "items", db.list("select product_id, name, unit, qty from sale_items where sale_id = :s order by name, id", "s", s.id("id")))));
        var forms = db.list("select id, number, total, valid_until, items::text as items from proformas where customer_id = :i and sale_id is null and cancelled_at is null and valid_until >= :d and store_id = any(:s) order by created_at desc limit 20", "i", id, "d", Range.today(), "s", Ctx.stores(null));
        forms.forEach(f -> f.put("items", json.readTree(f.str("items"))));
        out.put("proformas", forms);
        // I paguar më parë: kur vjen blerësi, malli dorëzohet nga arka.
        var goods = db.list("select s.id, s.number, s.sold_at, s.total, (select f.number from invoice_sales v join invoices f on f.id = v.invoice_id where v.sale_id = s.id) as invoice from sales s where s.customer_id = :i and s.goods_waiting and s.status = 'completed' and s.store_id = any(:s) order by s.sold_at", "i", id, "s", Ctx.stores(null));
        goods.forEach(g -> g.put("items", db.list("select name, unit, qty - returned_qty as qty from sale_items where sale_id = :s and qty > returned_qty order by name, id", "s", g.id("id"))));
        out.put("goods", goods);
        invoices.waiting(id).stream().filter(w -> w.bool("monthly") && w.get("month").equals(Range.today().withDayOfMonth(1))).findFirst().ifPresent(w -> out.put("month", w));
        invoices.problem(id).ifPresent(p -> out.put("problem", p));
        return out;
    }

    /* ── Faturat ── */
    public record Later(@NotNull UUID customerId, LocalDate dueDate) {}
    public record Month(@NotNull UUID customerId, @NotNull LocalDate month, LocalDate dueDate) {}

    @Access({Perm.SELL, Perm.SALES_VIEW, Perm.CUSTOMERS})
    @GetMapping("/invoices/{id}")
    public Map<String, Object> one(@PathVariable UUID id) {
        var i = db.one("select id, store_id, user_id, kind, number, total, customer_id, doc::text as doc from invoices where id = :i", "i", id);
        Ctx.store(i.id("storeId"));
        // Arkëtari i sheh faturat e veta, si shitjet.
        if (!Ctx.can(Perm.SALES_VIEW) && !Ctx.can(Perm.CUSTOMERS) && !Ctx.user().id().equals(i.id("userId"))
                && db.find("select 1 as x from invoice_sales v join sales s on s.id = v.sale_id where v.invoice_id = :i and s.user_id = :u", "i", id, "u", Ctx.user().id()).isEmpty()) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
        i.put("doc", json.readTree(i.str("doc")));
        i.put("email", db.one("select email from customers where id = :c", "c", i.id("customerId")).str("email"));
        return i;
    }

    /** Muajt dhe shitjet që presin faturën. */
    @Access(Perm.CUSTOMERS)
    @GetMapping("/invoices/waiting")
    public List<Db.Row> waiting() { return invoices.waiting(null); }

    /** Faturë për një shitje të kryer, kur biznesi e kërkon më vonë, ose kur asaj i mungonin të dhënat. */
    @Access({Perm.SELL, Perm.CUSTOMERS})
    @PostMapping("/invoices/sales/{id}")
    public Map<String, Object> later(@PathVariable UUID id, @Valid @RequestBody Later in) {
        return once.run(() -> {
            var s = db.one("select id, store_id, user_id, customer_id, status, doc, total, sold_at from sales where id = :i for no key update", "i", id);
            Ctx.store(s.id("storeId"));
            if (!Ctx.can(Perm.SALES_VIEW) && !Ctx.can(Perm.CUSTOMERS) && !Ctx.user().id().equals(s.id("userId"))) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
            var has = db.find("select i.number from invoices i join invoice_sales v on v.invoice_id = i.id where v.sale_id = :s", "s", id);
            if (has.isPresent()) throw ApiException.conflict("Kjo shitje e ka faturën " + has.get().str("number") + ".");
            if (!s.str("status").equals("completed")) throw ApiException.conflict("Shitja është anuluar.");
            LocalDate day = Range.day(s.time("soldAt"));
            if (s.get("doc") == null) {
                if (db.find("select 1 as x from fiscal_coupons c where c.sale_id = :s and c.type = 1 and c.status <> 'replaced' and" + com.marketetos.fiscal.FiscalService.COUNTS, "s", id).isPresent()) throw ApiException.conflict("Kjo shitje ka kupon fiskal. Bëni kthimin dhe shiteni përsëri me faturë.");
                if (Range.today().isAfter(InvoiceService.deadline(day))) throw ApiException.conflict("Afati ka kaluar: fatura lëshohet para datës 15 të muajit pas shitjes (ligji 05/L-037, neni 44.4).");
                if (s.num("total").compareTo(InvoiceService.CASH_LIMIT) > 0 && db.find("select 1 as x from sale_payments where sale_id = :s and method = 'cash'", "s", id).isPresent())
                    throw ApiException.conflict("Kjo shitje u pagua cash mbi 300 €. Mes bizneseve kjo shumë paguhet vetëm me bankë ose kartelë.");
            }
            if (s.id("customerId") != null && !s.id("customerId").equals(in.customerId())) throw ApiException.conflict("Kjo shitje është shënuar te një klient tjetër.");
            db.exec("update sales set customer_id = :c, doc = coalesce(doc, 'invoice') where id = :i", "c", in.customerId(), "i", id);
            return invoices.issue(in.customerId(), List.of(id), null, in.dueDate());
        });
    }

    /** Fatura e muajit: një dokument për të gjitha fletëdërgesat që presin. */
    @Access(Perm.CUSTOMERS)
    @PostMapping("/invoices/monthly")
    public Map<String, Object> monthly(@Valid @RequestBody Month in) {
        return once.run(() -> {
            LocalDate month = in.month().withDayOfMonth(1);
            // Klienti kyçet i pari: dy persona nuk e lëshojnë të njëjtën faturë.
            db.one("select id from customers where id = :c for no key update", "c", in.customerId());
            var ids = db.list("select id from sales s where customer_id = :c and doc is not null and status = 'completed' and store_id = any(:st) and " + Range.on("sold_at")
                    + " and not exists (select from invoice_sales v where v.sale_id = s.id) order by id for no key update", "c", in.customerId(), "st", Ctx.stores(null), "from", month, "to", month.plusMonths(1).minusDays(1), "tz", Range.tz()).stream().map(r -> r.id("id")).toList();
            if (ids.isEmpty()) throw ApiException.conflict("Për këtë muaj nuk ka blerje që presin faturën.");
            return invoices.issue(in.customerId(), ids, month, in.dueDate());
        });
    }

    /** PDF-ja e përgatit aplikacioni. Shkon vetëm te adresa e shkruar te biznesi, që programi të mos bëhet mjet për email-e të panjohura. */
    @Access(Perm.CUSTOMERS)
    @PostMapping("/invoices/{id}/email")
    public Map<String, Object> email(@PathVariable UUID id, @RequestParam MultipartFile file) throws IOException {
        var i = db.one("select i.number, i.kind, i.store_id, c.email, c.name from invoices i join customers c on c.id = i.customer_id where i.id = :i", "i", id);
        Ctx.store(i.id("storeId"));
        if (i.str("email") == null) throw ApiException.conflict("Te «" + i.str("name") + "» nuk është shkruar email-i.");
        byte[] b = file.getBytes();
        if (b.length < 100 || b.length > 3_000_000 || b[0] != '%' || b[1] != 'P' || b[2] != 'D' || b[3] != 'F') throw ApiException.bad("Skedari nuk është PDF.");
        if (db.one("select count(*) as n from audit_log where action = 'invoice.email' and created_at > now() - interval '1 day'").lng("n") >= MAILS_A_DAY) throw ApiException.conflict("U arrit kufiri prej " + MAILS_A_DAY + " email-esh në ditë.");
        String us = db.one("select name from businesses").str("name"), what = (i.str("kind").equals("credit") ? "Nota e kreditit " : "Fatura ") + i.str("number");
        mail.sendFile(i.str("email"), what + ", " + us, "Përshëndetje,\n\nE keni bashkëngjitur: " + what + " nga " + us + ".\nKjo është kopje; origjinali jepet në letër.", i.str("number") + ".pdf", b);
        audit.log("invoice.email", null, id, "Dërgoi me email " + what + " te " + i.str("name"));
        return Map.of("ok", true);
    }

    /** Malli i paguar më parë u mor: del fletëdërgesa. */
    @Access(Perm.SELL)
    @PostMapping("/sales/{id}/taken")
    public Map<String, Object> taken(@PathVariable UUID id) {
        return once.run(() -> {
            var s = db.one("select store_id, number, goods_waiting, delivery_no from sales where id = :i for no key update", "i", id);
            Ctx.store(s.id("storeId"));
            if (!s.bool("goodsWaiting")) throw ApiException.conflict("Malli i shitjes #" + s.get("number") + " është marrë më parë.");
            String no = s.str("deliveryNo") == null ? invoices.deliveryNo() : s.str("deliveryNo");
            db.exec("update sales set goods_waiting = false, delivery_no = :n where id = :i", "n", no, "i", id);
            audit.log("sale.taken", s.id("storeId"), id, "Dorëzoi mallin e shitjes #" + s.get("number") + ", fletëdërgesa " + no);
            return Map.of("deliveryNo", no);
        });
    }

    /* ── Profaturat ── */
    public record Proforma(@NotNull UUID id, @NotNull UUID storeId, @NotNull UUID customerId, @NotEmpty @Size(max = 500) List<@Valid Item> items, LocalDate validUntil) {}
    public record Paid(@NotNull UUID saleId, @NotNull UUID registerId, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount, @NotNull @Pattern(regexp = "bank|card") String method, LocalDate dueDate) {}

    @Access(Perm.SELL)
    @PostMapping("/proformas")
    public Map<String, Object> proforma(@Valid @RequestBody Proforma in) {
        return once.run(() -> {
            UUID store = Ctx.store(in.storeId());
            LocalDate today = Range.today(), until = in.validUntil() == null ? today.plusDays(14) : in.validUntil();
            if (until.isBefore(Once.late().isPresent() ? until : today) || until.isAfter(today.plusDays(365))) throw ApiException.bad("Afati i profaturës nuk është i saktë.");
            var c = db.one("select name from customers where id = :c and active", "c", in.customerId());
            boolean vat = db.one("select vat_registered from businesses").bool("vatRegistered");
            var rows = new ArrayList<Db.Row>();
            var kept = new ArrayList<Map<String, Object>>();
            var rates = new HashMap<BigDecimal, BigDecimal>();
            BigDecimal total = Money.ZERO;
            for (var i : in.items()) {
                var p = db.one("select name, unit, sale_price, vat_rate from products where id = :p", "p", i.productId());
                BigDecimal d = Money.nz(i.discount()), gross = Money.round(i.unitPrice().multiply(i.qty()));
                if (d.compareTo(gross) > 0) throw ApiException.bad("Zbritja e «" + p.str("name") + "» është më e madhe se çmimi.");
                if (d.signum() > 0 || i.unitPrice().compareTo(p.num("salePrice")) != 0) if (Once.late().isEmpty()) Ctx.require(Perm.DISCOUNT);
                BigDecimal rate = vat ? p.num("vatRate") : BigDecimal.ZERO, t = gross.subtract(d), before = rates.getOrDefault(rate, Money.ZERO);
                rates.put(rate, before.add(t));
                var r = new Db.Row();
                r.putAll(Map.of("name", p.str("name"), "unit", p.str("unit"), "qty", i.qty(), "unitPrice", i.unitPrice(), "discount", d, "total", t, "vatRate", rate, "vat", Money.vatOf(before.add(t), rate).subtract(Money.vatOf(before, rate))));
                rows.add(r);
                kept.add(Map.of("productId", i.productId(), "name", p.str("name"), "unit", p.str("unit"), "qty", i.qty(), "unitPrice", i.unitPrice(), "discount", d));
                total = total.add(t);
            }
            if (total.signum() == 0) throw ApiException.bad("Profatura nuk bëhet për 0,00 €.");
            String no = invoices.proformaNo();
            var doc = invoices.proforma(in.customerId(), no, until, rows);
            db.exec("insert into proformas (id, store_id, customer_id, number, items, doc, total, valid_until, user_id) values (:i, :s, :c, :n, :l::jsonb, :d::jsonb, :t, :v, :u)", "i", in.id(), "s", store, "c", in.customerId(), "n", no,
                    "l", json.writeValueAsString(kept), "d", json.writeValueAsString(doc), "t", total, "v", until, "u", Ctx.user().id());
            audit.log("proforma.create", store, in.id(), "Profaturë " + no + " për " + c.str("name") + " (" + Money.fmt(total) + ")");
            return Map.of("id", in.id(), "number", no, "total", total);
        });
    }

    @Access({Perm.SELL, Perm.CUSTOMERS})
    @GetMapping("/proformas/{id}")
    public Map<String, Object> proforma(@PathVariable UUID id) {
        var p = db.one("select id, store_id, customer_id, number, total, valid_until, sale_id, cancelled_at, items::text as items, doc::text as doc from proformas where id = :i", "i", id);
        Ctx.store(p.id("storeId"));
        p.put("items", json.readTree(p.str("items")));
        p.put("doc", json.readTree(p.str("doc")));
        return p;
    }

    @Access({Perm.SELL, Perm.CUSTOMERS})
    @PostMapping("/proformas/{id}/cancel")
    public Map<String, Object> cancel(@PathVariable UUID id) {
        var p = db.one("select store_id, number, sale_id, cancelled_at from proformas where id = :i for no key update", "i", id);
        Ctx.store(p.id("storeId"));
        if (p.get("saleId") != null) throw ApiException.conflict("Profatura " + p.str("number") + " është bërë faturë.");
        if (p.get("cancelledAt") == null) {
            db.exec("update proformas set cancelled_at = now() where id = :i", "i", id);
            audit.log("proforma.cancel", p.id("storeId"), id, "Anuloi profaturën " + p.str("number"));
        }
        return Map.of("ok", true);
    }

    /**
     * Pagesa erdhi para se të merret malli. Ligji (nenet 22.3 dhe 44.1.2) kërkon faturë atë ditë, prandaj bëhet shitja me faturë për tërë shumën:
     * malli ndahet nga stoku dhe pret të merret, dhe çka nuk u pagua mbetet borxh me afat.
     */
    @Access(Perm.CUSTOMERS)
    @PostMapping("/proformas/{id}/paid")
    public Map<String, Object> paid(@PathVariable UUID id, @Valid @RequestBody Paid in) {
        Ctx.require(Perm.SELL);
        return once.run(() -> {
            var p = db.one("select customer_id, store_id, number, total, items::text as items from proformas where id = :i", "i", id);
            Ctx.store(p.id("storeId"));
            if (in.amount().compareTo(p.num("total")) > 0) throw ApiException.bad("Pagesa është më e madhe se profatura (" + Money.fmt(p.num("total")) + ").");
            if (!db.one("select store_id from registers where id = :r", "r", in.registerId()).id("storeId").equals(p.id("storeId"))) throw ApiException.bad("Arka i takon një pike tjetër.");
            UUID shift = db.find("select id from shifts where register_id = :r and closed_at is null", "r", in.registerId()).orElseThrow(() -> ApiException.conflict("Hapni arkën para këtij veprimi.")).id("id");
            var items = new ArrayList<Item>();
            for (var i : json.readTree(p.str("items"))) items.add(new Item(UUID.fromString(i.get("productId").asString()), i.get("qty").decimalValue(), i.get("unitPrice").decimalValue(), i.get("discount").decimalValue()));
            var out = sales.sell(new SaleService.Sale(in.saleId(), in.registerId(), shift, p.id("customerId"), null, null, false, items, List.of(new SaleService.Pay("credit", p.num("total"))), null, null, null, "invoice", in.dueDate(), id), in.amount());
            var invoice = db.one("select i.id, i.number from invoices i join invoice_sales v on v.invoice_id = i.id where v.sale_id = :s", "s", in.saleId());
            db.exec("insert into customer_ledger (customer_id, type, amount, method, ref_id, note, user_id, created_at, invoice_id) values (:c, 'payment', :a, :m, :r, :n, :u, :at, :i)", "c", p.id("customerId"), "a", in.amount().negate(), "m", in.method(),
                    "r", UUID.randomUUID(), "n", "Sipas profaturës " + p.str("number"), "u", Ctx.user().id(), "at", Once.at(), "i", invoice.id("id"));
            audit.log("proforma.paid", p.id("storeId"), id, "Erdhi pagesa " + Money.fmt(in.amount()) + " për profaturën " + p.str("number") + ", fatura " + invoice.str("number"));
            return out;
        });
    }
}
