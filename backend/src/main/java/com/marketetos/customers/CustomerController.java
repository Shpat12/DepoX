package com.marketetos.customers;

import com.marketetos.core.*;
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

    public CustomerController(Db db, Once once, Audit audit, ShiftService shifts, SaleService sales) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.shifts = shifts;
        this.sales = sales;
    }

    public record Customer(@NotBlank @Size(max = 120) String name, String phone, String note, @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal creditLimit,
                           @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal openingDebt, UUID id) {}
    public record Payment(@NotNull UUID id, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount,
                          @NotNull @Pattern(regexp = "till|card|bank") String method, UUID registerId, String note) {}

    @Access(Perm.CUSTOMERS)
    @GetMapping
    public List<Db.Row> list() {
        return db.list("""
                select c.id, c.name, c.phone, c.note, c.credit_limit, c.reminded_at, coalesce(l.balance, 0) as balance, l.last_payment
                from customers c left join (select customer_id, sum(amount) as balance, max(created_at) filter (where type = 'payment') as last_payment from customer_ledger group by customer_id) l
                  on l.customer_id = c.id where c.active order by coalesce(l.balance, 0) desc, c.name""");
    }

    @Access(Perm.CUSTOMERS)
    @GetMapping("/{id}")
    public Map<String, Object> detail(@PathVariable UUID id) {
        var out = new LinkedHashMap<String, Object>(db.one("select id, name, phone, note, credit_limit, reminded_at from customers where id = :id", "id", id));
        out.put("balance", sales.balance(id));
        out.put("ledger", db.list("select l.id, l.type, l.amount, l.method, l.note, l.ref_id, l.created_at, u.full_name as user_name from customer_ledger l join users u on u.id = l.user_id where l.customer_id = :id order by l.id desc limit 300", "id", id));
        return out;
    }

    @Access(Perm.CUSTOMERS)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Customer in) {
        return once.run(() -> {
            UUID id = db.one("insert into customers (id, name, phone, note, credit_limit) values (coalesce(:id::uuid, gen_random_uuid()), :n, :p, :o, :l) returning id", "id", in.id(),
                    "n", in.name().trim(), "p", in.phone(), "o", in.note(), "l", in.creditLimit()).id("id");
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
        audit.log("customer.update", null, id, "Ndryshoi klientin " + in.name() + ", limiti: " + (in.creditLimit() == null ? "pa limit" : Money.fmt(in.creditLimit())));
        return Map.of("ok", true);
    }

    @Access(Perm.CUSTOMERS)
    @DeleteMapping("/{id}")
    public Map<String, Object> remove(@PathVariable UUID id) {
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
        var c = db.one("select name from customers where id = :id for update", "id", id);
        if (db.find("select id from customer_ledger where ref_id = :r and type = 'payment'", "r", in.id()).isEmpty()) {
            UUID shift = in.method().equals("till") ? shifts.requireOpen(in.registerId()) : null;
            BigDecimal balance = sales.balance(id);
            if (in.amount().compareTo(balance) > 0) throw ApiException.bad("Pagesa është më e madhe se borxhi (" + Money.fmt(balance) + ").");
            db.exec("insert into customer_ledger (customer_id, type, amount, method, ref_id, note, user_id, created_at) values (:c, 'payment', :a, :m, :r, :n, :u, :at)",
                    "c", id, "a", in.amount().negate(), "m", in.method(), "r", in.id(), "n", in.note(), "u", Ctx.user().id(), "at", Once.at());
            if (shift != null) shifts.cash(shift, "customer_payment", in.amount(), "Pagesë borxhi: " + c.str("name"), in.id());
            audit.log("customer.payment", null, id, c.str("name") + " pagoi " + Money.fmt(in.amount()) + " borxh");
        }
        return Map.of("balance", sales.balance(id));
    }
}
