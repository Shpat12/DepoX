package com.marketetos.customers;

import com.marketetos.core.*;
import com.marketetos.invoices.InvoiceService;
import com.marketetos.auth.MailService;
import com.marketetos.pos.SaleService;
import com.marketetos.pos.ShiftService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.*;

/** Fletorja e borxheve të klientëve. */
@RestController
@RequestMapping("/api/customers")
@Transactional
public class CustomerController {
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final ShiftService shifts;
    private final SaleService sales;
    private final InvoiceService invoices;

    public CustomerController(Db db, Once once, Audit audit, ShiftService shifts, SaleService sales, InvoiceService invoices) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.shifts = shifts;
        this.sales = sales;
        this.invoices = invoices;
    }

    /** Fushat e biznesit që mungojnë (null) nuk preken: aplikacioni i vjetër nuk i njeh. Teksti bosh i fshin. */
    public record Customer(@NotBlank @Size(max = 120) String name, String phone, String note, @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal creditLimit,
                           @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal openingDebt, UUID id,
                           Boolean company, @Size(max = 20) String taxNumber, @Size(max = 20) String vatNumber, @Size(max = 200) String address, @Size(max = 200) String email, @Min(0) @Max(180) Integer dueDays) {}
    public record Payment(@NotNull UUID id, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount,
                          @NotNull @Pattern(regexp = "till|card|bank") String method, UUID registerId, String note, UUID invoiceId) {}

    /** NUI dhe numri i TVSH-së kontrollohen, dhe i njëjti NUI nuk hyn dy herë. */
    private void business(UUID id, Customer in) {
        if (Boolean.TRUE.equals(in.company()) && (in.taxNumber() == null || in.taxNumber().isBlank())) throw ApiException.bad("Shkruani NUI-n e biznesit.");
        String nui = TaxNumber.nuiOrNull(in.taxNumber()), vat = TaxNumber.vatOrNull(in.vatNumber()), mail = in.email() == null ? null : in.email().trim();
        if (mail != null && !mail.isEmpty() && !mail.matches(MailService.ADDRESS)) throw ApiException.bad("Adresa e email-it nuk është e saktë.");
        if (nui != null) db.find("select name from customers where active and company and tax_number = :n and id <> :i", "n", nui, "i", id).ifPresent(c -> { throw ApiException.conflict("Biznesi «" + c.str("name") + "» e ka tashmë këtë NUI."); });
        db.exec("""
                update customers set company = coalesce(:c, company), tax_number = case when :hn then :n else tax_number end, vat_number = case when :hv then :v else vat_number end,
                  address = case when :ha then nullif(:a, '') else address end, email = case when :hm then nullif(:m, '') else email end, due_days = coalesce(:d, due_days) where id = :i""",
                "c", in.company(), "hn", in.taxNumber() != null, "n", nui, "hv", in.vatNumber() != null, "v", vat, "ha", in.address() != null, "a", in.address() == null ? null : in.address().trim(), "hm", mail != null, "m", mail, "d", in.dueDays(), "i", id);
    }

    @Access(Perm.CUSTOMERS)
    @GetMapping
    public List<Db.Row> list() {
        var rows = db.list("""
                select c.id, c.name, c.phone, c.note, c.credit_limit, c.reminded_at, c.company, c.tax_number, c.vat_number, c.address, c.email, c.due_days, coalesce(l.balance, 0) as balance, l.last_payment
                from customers c left join (select customer_id, sum(amount) as balance, max(created_at) filter (where type = 'payment') as last_payment from customer_ledger group by customer_id) l
                  on l.customer_id = c.id where c.active order by coalesce(l.balance, 0) desc, c.name""");
        if (rows.stream().noneMatch(r -> r.bool("company"))) return rows;
        var totals = invoices.totals();
        var waiting = new HashMap<UUID, BigDecimal>();
        invoices.waiting(null).forEach(w -> waiting.merge(w.id("id"), w.num("total"), BigDecimal::add));
        for (var r : rows) if (r.bool("company")) {
            r.putAll(totals.getOrDefault(r.id("id"), Map.of()));
            if (waiting.get(r.id("id")) instanceof BigDecimal w) r.put("waiting", w);
        }
        return rows;
    }

    @Access(Perm.CUSTOMERS)
    @GetMapping("/{id}")
    public Map<String, Object> detail(@PathVariable UUID id) {
        var out = new LinkedHashMap<String, Object>(db.one("select id, name, phone, note, credit_limit, reminded_at, company, tax_number, vat_number, address, email, due_days from customers where id = :id", "id", id));
        out.put("balance", sales.balance(id));
        out.put("ledger", db.list("select l.id, l.type, l.amount, l.method, l.note, l.ref_id, l.created_at, u.full_name as user_name from customer_ledger l join users u on u.id = l.user_id where l.customer_id = :id order by l.id desc limit 300", "id", id));
        if (Boolean.TRUE.equals(out.get("company"))) {
            out.put("invoices", invoices.list(id));
            out.put("waiting", invoices.waiting(id));
            out.put("deliveries", db.list("select id, number, delivery_no, sold_at, total, goods_waiting from sales s where customer_id = :id and status = 'completed' and store_id = any(:s) and (goods_waiting or doc = 'monthly' and not exists (select from invoice_sales v where v.sale_id = s.id)) order by sold_at desc limit 200", "id", id, "s", Ctx.stores(null)));
            out.put("proformas", db.list("select id, number, total, created_at, valid_until, sale_id, cancelled_at from proformas where customer_id = :id order by created_at desc limit 50", "id", id));
            out.put("year", db.one("select coalesce(sum(s.total), 0) - coalesce((select sum(r.total) from returns r join sales x on x.id = r.sale_id where x.customer_id = :id and r.created_at >= :f::timestamp at time zone :tz), 0) as v"
                    + " from sales s where s.customer_id = :id and s.status = 'completed' and s.sold_at >= :f::timestamp at time zone :tz", "id", id, "f", Range.today().withDayOfYear(1), "tz", Range.tz()).num("v"));
            invoices.problem(id).ifPresent(p -> out.put("problem", p));
        }
        return out;
    }

    @Access(Perm.CUSTOMERS)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Customer in) {
        return once.run(() -> {
            UUID id = db.one("insert into customers (id, name, phone, note, credit_limit) values (coalesce(:id::uuid, gen_random_uuid()), :n, :p, :o, :l) returning id", "id", in.id(),
                    "n", in.name().trim(), "p", in.phone(), "o", in.note(), "l", in.creditLimit()).id("id");
            business(id, in);
            if (Money.nz(in.openingDebt()).signum() > 0) sales.ledger(id, "opening", in.openingDebt(), null, "Borxhi i mëparshëm");
            audit.log("customer.create", null, id, "Klient i ri: " + in.name() + (Money.nz(in.openingDebt()).signum() > 0 ? ", borxh fillestar " + Money.fmt(in.openingDebt()) : ""));
            return Map.of("id", id);
        });
    }

    @Access(Perm.CUSTOMERS)
    @PutMapping("/{id}")
    public Map<String, Object> edit(@PathVariable UUID id, @Valid @RequestBody Customer in) {
        db.one("update customers set name = :n, phone = :p, note = :o, credit_limit = :l where id = :id returning id",
                "n", in.name().trim(), "p", in.phone(), "o", in.note(), "l", in.creditLimit(), "id", id);
        business(id, in);
        audit.log("customer.update", null, id, "Ndryshoi klientin " + in.name() + ", limiti: " + (in.creditLimit() == null ? "pa limit" : Money.fmt(in.creditLimit())));
        return Map.of("ok", true);
    }

    @Access(Perm.CUSTOMERS)
    @DeleteMapping("/{id}")
    public Map<String, Object> remove(@PathVariable UUID id) {
        db.one("select id from customers where id = :id for no key update", "id", id); // pret shitjen me borxh që po kryhet tani
        if (sales.balance(id).signum() != 0) throw ApiException.conflict("Klienti ka borxh të hapur.");
        var c = db.one("update customers set active = false where id = :id returning name", "id", id);
        audit.log("customer.delete", null, id, "Fshiu klientin " + c.str("name"));
        return Map.of("ok", true);
    }

    /** Kujtesa u hap në WhatsApp, Viber ose SMS; a u dërgua vërtet, programi nuk e di. */
    @Access(Perm.CUSTOMERS)
    @PostMapping("/{id}/reminded")
    public Map<String, Object> reminded(@PathVariable UUID id) {
        var c = db.one("update customers set reminded_at = :at where id = :id returning name", "at", Once.at(), "id", id);
        audit.log("customer.remind", null, id, "Kujtesë borxhi për " + c.str("name"));
        return Map.of("ok", true);
    }

    @Access(Perm.CUSTOMERS)
    @PostMapping("/{id}/payments")
    public Map<String, Object> pay(@PathVariable UUID id, @Valid @RequestBody Payment in) {
        // Arka para klientit, si te shitja.
        UUID shift = in.method().equals("till") && db.find("select id from customer_ledger where ref_id = :r and type = 'payment'", "r", in.id()).isEmpty() ? shifts.requireOpen(in.registerId()) : null;
        var c = db.one("select name from customers where id = :id for no key update", "id", id);
        if (db.find("select id from customer_ledger where ref_id = :r and type = 'payment'", "r", in.id()).isEmpty()) {
            invoices.checkPayment(id, in.invoiceId(), in.amount(), in.method().equals("till"));
            BigDecimal balance = sales.balance(id);
            if (in.amount().compareTo(balance) > 0) throw ApiException.bad("Pagesa është më e madhe se borxhi (" + Money.fmt(balance) + ").");
            db.exec("insert into customer_ledger (customer_id, type, amount, method, ref_id, note, user_id, created_at, invoice_id) values (:c, 'payment', :a, :m, :r, :n, :u, :at, :i)", "i", in.invoiceId(),
                    "c", id, "a", in.amount().negate(), "m", in.method(), "r", in.id(), "n", in.note(), "u", Ctx.user().id(), "at", Once.at());
            if (shift != null) shifts.cash(shift, "customer_payment", in.amount(), "Pagesë borxhi: " + c.str("name"), in.id());
            audit.log("customer.payment", null, id, c.str("name") + " pagoi " + Money.fmt(in.amount()) + " borxh");
        }
        return Map.of("balance", sales.balance(id));
    }
}
