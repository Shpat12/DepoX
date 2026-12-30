package com.marketetos.pos;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api/shifts")
@Transactional
public class ShiftController {
    private final Db db;
    private final Once once;
    private final ShiftService shifts;
    private final Audit audit;

    public ShiftController(Db db, Once once, ShiftService shifts, Audit audit) {
        this.db = db;
        this.once = once;
        this.shifts = shifts;
        this.audit = audit;
    }

    public record Open(@NotNull UUID id, @NotNull UUID registerId, @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal openingFloat, Instant openedAt, String note, boolean join) {}
    public record Cash(@NotNull @Pattern(regexp = "in|out") String type, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount, @NotBlank(message = "shkruani arsyen") String note) {}
    public record Close(@NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal countedCash, String note) {}

    @Access(Perm.SELL)
    @PostMapping("/open")
    public Map<String, Object> open(@Valid @RequestBody Open in) {
        Instant now = Instant.now();
        Instant at = in.openedAt() == null || in.openedAt().isAfter(now) ? now : in.openedAt();
        // Arka mund të jetë hapur ndërkohë nga një pajisje tjetër: puna e bërë pa internet i bashkohet atij turni.
        if (in.join()) {
            var open = db.find("select id, store_id from shifts where register_id = :r and closed_at is null", "r", in.registerId());
            if (open.isPresent()) {
                Ctx.store(open.get().id("storeId"));
                return Map.of("id", open.get().id("id"));
            }
        }
        return Map.of("id", shifts.open(in.id(), in.registerId(), in.openingFloat(), at, in.note()));
    }

    private Db.Row openShift(UUID id) {
        var s = db.one("select s.*, r.name as register from shifts s join registers r on r.id = s.register_id where s.id = :id for no key update of s", "id", id);
        Ctx.store(s.id("storeId"));
        if (s.get("closedAt") != null) throw ApiException.conflict("Kjo arkë është mbyllur.");
        return s;
    }

    @Access(Perm.SELL)
    @PostMapping("/{id}/cash")
    public Map<String, Object> cash(@PathVariable UUID id, @Valid @RequestBody Cash in) {
        return once.run(() -> {
            var s = openShift(id);
            boolean out = in.type().equals("out");
            shifts.cash(id, in.type(), out ? in.amount().negate() : in.amount(), in.note(), null);
            audit.log("cash." + in.type(), s.id("storeId"), id, (out ? "Tërheqje nga arka «" : "Depozitë në arkën «") + s.str("register") + "»: " + Money.fmt(in.amount()) + " (" + in.note() + ")");
            return Map.of("ok", true);
        });
    }

    @Access({Perm.SELL, Perm.SHIFTS})
    @PostMapping("/{id}/close")
    public Map<String, Object> close(@PathVariable UUID id, @Valid @RequestBody Close in) {
        return once.run(() -> {
            var s = openShift(id);
            BigDecimal expected = shifts.expected(id);
            db.exec("update shifts set closed_at = greatest(:at, opened_at), closed_by = :u, expected_cash = :e, counted_cash = :c, note = coalesce(:n, note) where id = :id",
                    "u", Ctx.user().id(), "e", expected, "c", in.countedCash(), "n", in.note(), "id", id, "at", Once.at());
            BigDecimal diff = in.countedCash().subtract(expected);
            audit.log("shift.close", s.id("storeId"), id, "Mbylli arkën «" + s.str("register") + "»: sistemi " + Money.fmt(expected) + ", reale "
                    + Money.fmt(in.countedCash()) + ", diferenca " + (diff.signum() > 0 ? "+" : "") + Money.fmt(diff));
            return detail(id);
        });
    }

    @Access({Perm.SHIFTS, Perm.SELL})
    @GetMapping
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        return db.list("select s.id, s.opened_at, s.closed_at, s.opening_float, s.expected_cash, s.counted_cash, s.difference, r.name as register, st.name as store,"
                        + " o.full_name as opened_by, c.full_name as closed_by, (select coalesce(sum(total), 0) from sales x where x.shift_id = s.id and x.status = 'completed') as sales"
                        + " from shifts s join registers r on r.id = s.register_id join stores st on st.id = s.store_id join users o on o.id = s.opened_by left join users c on c.id = s.closed_by"
                        + " where s.store_id = any(:stores) and (:all or s.opened_by = :me) and (s.closed_at is null or " + Range.on("s.opened_at") + ") order by s.opened_at desc limit 500",
                "stores", Ctx.stores(storeId), "all", Ctx.can(Perm.SHIFTS), "me", Ctx.user().id(), "from", r.from(), "to", r.to(), "tz", Range.tz())
                .stream().peek(this::hideOpenSales).toList();
    }

    private void hideOpenSales(Db.Row s) { if (s.get("closedAt") == null && !Ctx.can(Perm.SHIFTS)) s.remove("sales"); }

    /**
     * Raporti i turnit. Arkëtari pa privilegjin «mbylljet» nuk e sheh shumën e pritur para se të numërojë paratë
     * (numërim i verbër), përndryshe diferencat fshihen lehtë.
     */
    @Access({Perm.SHIFTS, Perm.SELL})
    @GetMapping("/{id}")
    public Map<String, Object> detail(@PathVariable UUID id) {
        var s = db.one("""
                select s.*, r.name as register, st.name as store, o.full_name as opened_by_name, c.full_name as closed_by_name
                from shifts s join registers r on r.id = s.register_id join stores st on st.id = s.store_id
                join users o on o.id = s.opened_by left join users c on c.id = s.closed_by where s.id = :id""", "id", id);
        Ctx.store(s.id("storeId"));
        boolean open = s.get("closedAt") == null, manager = Ctx.can(Perm.SHIFTS);
        if (!manager && !Ctx.user().id().equals(s.id("openedBy")) && !Ctx.user().id().equals(s.id("closedBy")))
            throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
        var out = new LinkedHashMap<String, Object>(s);
        out.put("movements", db.list("select m.type, m.amount, m.note, m.created_at, u.full_name as user_name from cash_movements m join users u on u.id = m.user_id where m.shift_id = :id order by m.created_at", "id", id));
        if (open && !manager) {
            out.put("blind", true);
            return out;
        }
        if (open) out.put("expectedCash", shifts.expected(id));
        out.put("payments", db.list("select p.method, sum(p.amount) as amount from sale_payments p join sales x on x.id = p.sale_id where x.shift_id = :id and x.status = 'completed' group by p.method order by p.method", "id", id));
        out.put("totals", db.one("""
                select count(*) filter (where status = 'completed') as sales, coalesce(sum(total) filter (where status = 'completed'), 0) as total,
                  coalesce(sum(discount) filter (where status = 'completed'), 0) as discount, coalesce(sum(vat_total) filter (where status = 'completed'), 0) as vat,
                  count(*) filter (where status = 'voided') as voids, coalesce(sum(total) filter (where status = 'voided'), 0) as voided,
                  (select count(*) from returns r where r.shift_id = :id) as returns,
                  (select coalesce(sum(r.total), 0) from returns r where r.shift_id = :id) as returned
                from sales where shift_id = :id""", "id", id));
        out.put("cashiers", db.list("select u.full_name as name, count(*) as sales, sum(x.total) as total from sales x join users u on u.id = x.user_id where x.shift_id = :id and x.status = 'completed' group by u.id, u.full_name order by total desc", "id", id));
        return out;
    }
}
