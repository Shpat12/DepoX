package com.marketetos.finance;

import com.marketetos.core.*;
import com.marketetos.pos.ShiftService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api/expenses")
@Transactional
public class ExpenseController {
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final ShiftService shifts;

    public ExpenseController(Db db, Once once, Audit audit, ShiftService shifts) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.shifts = shifts;
    }

    public record Expense(@NotNull UUID id, @NotNull UUID storeId, @NotBlank @Size(max = 60) String category, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount,
                          @NotNull @Pattern(regexp = "cash|till|card|bank") String method, UUID registerId, LocalDate spentOn, String note,
                          UUID recurringId, LocalDate forMonth, UUID staffId, @Pattern(regexp = "advance|wage") String staffKind) {}
    public record Recurring(@NotNull UUID id, @NotNull UUID storeId, @NotBlank @Size(max = 60) String category, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount,
                            @Min(1) @Max(31) int day, int every, LocalDate startsOn, @Size(max = 300) String note) {}
    public record Month(@NotNull LocalDate month) {}

    @Access(Perm.EXPENSES)
    @GetMapping
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        // Rrogën me emër e sheh vetëm kush ka të drejtën për rrogat; të tjerët shohin vetëm «Pagat».
        return db.list("""
                select e.id, e.category, e.amount, e.method, e.spent_on, case when e.staff_id is null or :pay then e.note end as note, e.for_month, e.staff_kind, s.name as store, u.full_name as user_name from expenses e
                join stores s on s.id = e.store_id join users u on u.id = e.user_id
                where e.store_id = any(:s) and e.deleted_at is null and e.spent_on between :from and :to order by e.spent_on desc, e.created_at desc limit 1000""",
                "s", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "pay", Ctx.can(Perm.PAY));
    }

    @Access(Perm.EXPENSES)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Expense in) {
        Ctx.store(in.storeId());
        if (db.find("select id from expenses where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        LocalDate month = in.forMonth() == null ? null : in.forMonth().withDayOfMonth(1);
        if ((in.recurringId() != null || in.staffId() != null) && month == null) throw ApiException.bad("Mungon muaji i pagesës.");
        if (in.recurringId() != null) {
            // Rregulli kyçet: dy pajisje që e paguajnë njëherësh nuk e shënojnë dy herë.
            var r = db.one("select store_id, category from recurring_expenses where id = :r for no key update", "r", in.recurringId());
            if (!r.id("storeId").equals(in.storeId())) throw ApiException.bad("Shpenzimi i takon një pike tjetër.");
            if (db.find("select id from expenses where recurring_id = :r and for_month = :m and deleted_at is null", "r", in.recurringId(), "m", month).isPresent())
                throw ApiException.conflict(r.str("category") + " për " + MONTH.format(month) + " është paguar tashmë.");
        }
        String category = in.category().trim(), note = in.note();
        if (in.staffId() != null) {
            Ctx.require(Perm.PAY);
            if (in.staffKind() == null) throw ApiException.bad("Zgjidhni paradhënie ose rrogë.");
            String who = db.one("select full_name from users where id = :u and business_id is not null", "u", in.staffId()).str("fullName");
            category = "Pagat";
            note = (in.staffKind().equals("advance") ? "Paradhënie: " : "Rroga: ") + who + ", " + MONTH.format(month) + (note == null || note.isBlank() ? "" : ". " + note.trim());
        }
        UUID shift = null;
        if (in.method().equals("till")) {
            shift = shifts.requireOpen(in.registerId());
            if (!db.one("select store_id from shifts where id = :s", "s", shift).id("storeId").equals(in.storeId())) throw ApiException.bad("Arka i takon një pike tjetër.");
        }
        db.exec("insert into expenses (id, store_id, category, amount, method, shift_id, spent_on, note, user_id, recurring_id, for_month, staff_id, staff_kind) values (:id, :s, :c, :a, :m, :sh, :d, :n, :u, :r, :mo, :st, :sk)",
                "id", in.id(), "s", in.storeId(), "c", category, "a", in.amount(), "m", in.method(), "sh", shift,
                "d", in.spentOn() == null || shift != null ? Range.day(Once.at()) : in.spentOn(), "n", note, "u", Ctx.user().id(), "r", in.recurringId(), "mo", month, "st", in.staffId(), "sk", in.staffId() == null ? null : in.staffKind());
        if (shift != null) shifts.cash(shift, "expense", in.amount().negate(), category, in.id());
        audit.log("expense.create", in.storeId(), in.id(), in.staffId() == null ? "Shpenzim " + category + ": " + Money.fmt(in.amount()) : note);
        return Map.of("id", in.id());
    }

    // ── Shpenzimet që përsëriten ──
    private static final java.time.format.DateTimeFormatter MONTH = java.time.format.DateTimeFormatter.ofPattern("MM.yyyy");

    /** Muajt e papaguar të çdo rregulli deri në :until; muaji pa ditën e zgjedhur e ka afatin ditën e fundit. */
    static final String DUE = """
            select r.id, r.store_id, r.category, r.note, r.amount, r.day, r.every, m.month, m.due from recurring_expenses r cross join lateral (
              select g::date as month, g::date + least(r.day, extract(day from g + interval '1 month' - interval '1 day')::int) - 1 as due
              from generate_series(date_trunc('month', r.starts_on::timestamp), :until::timestamp, make_interval(months => r.every)) g) m
            where r.active and r.store_id = any(:stores) and m.due between r.starts_on and :until::date
              and not exists (select from expenses e where e.recurring_id = r.id and e.for_month = m.month and e.deleted_at is null)
              and not exists (select from recurring_skips k where k.recurring_id = r.id and k.month = m.month)""";

    /** Çdo rregull me muajin e parë të papaguar, dhe sa muaj kanë mbetur pas. */
    @Access(Perm.EXPENSES)
    @GetMapping("/recurring")
    public List<Db.Row> recurring(@RequestParam(required = false) UUID storeId) {
        return db.list("select r.id, r.store_id, s.name as store, r.category, r.note, r.amount, r.day, r.every, r.starts_on, d.month, d.due, coalesce(d.late, 0) as late from recurring_expenses r join stores s on s.id = r.store_id"
                        + " left join (select id, min(month) as month, min(due) as due, count(*) filter (where due < :today) as late from (" + DUE + ") x group by id) d on d.id = r.id where r.active and r.store_id = any(:stores) order by d.due nulls last, r.category",
                "stores", Ctx.stores(storeId), "until", Range.today().plusDays(400), "today", Range.today());
    }

    @Access(Perm.EXPENSES)
    @PostMapping("/recurring")
    public Map<String, Object> addRecurring(@Valid @RequestBody Recurring in) {
        Ctx.store(in.storeId());
        if (db.find("select id from recurring_expenses where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        db.exec("insert into recurring_expenses (id, store_id, category, note, amount, day, every, starts_on, user_id) values (:id, :s, :c, :n, :a, :d, :e, :f, :u)", "id", in.id(), "s", in.storeId(), "c", in.category().trim(), "n", in.note(), "a", in.amount(),
                "d", in.day(), "e", every(in), "f", starts(in), "u", Ctx.user().id());
        audit.log("expense.recurring", in.storeId(), in.id(), "Shpenzim që përsëritet: " + in.category().trim() + ", " + Money.fmt(in.amount()) + ", data " + in.day());
        return Map.of("id", in.id());
    }

    private static int every(Recurring in) {
        if (!Set.of(1, 2, 3, 6, 12).contains(in.every())) throw ApiException.bad("Zgjidhni çdo sa muaj përsëritet.");
        return in.every();
    }

    private static LocalDate starts(Recurring in) {
        LocalDate today = Range.today(), d = in.startsOn() == null ? today : in.startsOn();
        if (d.isBefore(today.minusDays(366)) || d.isAfter(today.plusDays(366))) throw ApiException.bad("Data e fillimit është shumë larg.");
        return d;
    }

    @Access(Perm.EXPENSES)
    @PutMapping("/recurring/{id}")
    public Map<String, Object> editRecurring(@PathVariable UUID id, @Valid @RequestBody Recurring in) {
        var old = db.one("select store_id, amount, starts_on from recurring_expenses where id = :id and active for no key update", "id", id);
        Ctx.store(old.id("storeId"));
        db.exec("update recurring_expenses set category = :c, note = :n, amount = :a, day = :d, every = :e where id = :id", "c", in.category().trim(), "n", in.note(), "a", in.amount(), "d", in.day(), "e", every(in), "id", id);
        audit.log("expense.recurring", old.id("storeId"), id, "Ndryshoi shpenzimin që përsëritet " + in.category().trim() + ": " + Money.fmt(old.num("amount")) + " → " + Money.fmt(in.amount()) + ", data " + in.day());
        return Map.of("ok", true);
    }

    @Access(Perm.EXPENSES)
    @DeleteMapping("/recurring/{id}")
    public Map<String, Object> removeRecurring(@PathVariable UUID id) {
        return once.run(() -> {
            var r = db.one("select store_id, category from recurring_expenses where id = :id and active for no key update", "id", id);
            Ctx.store(r.id("storeId"));
            db.exec("update recurring_expenses set active = false where id = :id", "id", id);
            audit.log("expense.recurring", r.id("storeId"), id, "Ndali shpenzimin që përsëritet: " + r.str("category"));
            return Map.of("ok", true);
        });
    }

    /** Ky muaj nuk paguhet; muaji tjetër pyetet përsëri. */
    @Access(Perm.EXPENSES)
    @PostMapping("/recurring/{id}/skip")
    public Map<String, Object> skip(@PathVariable UUID id, @Valid @RequestBody Month in) {
        var r = db.one("select store_id, category from recurring_expenses where id = :id for no key update", "id", id);
        Ctx.store(r.id("storeId"));
        LocalDate month = in.month().withDayOfMonth(1);
        if (db.exec("insert into recurring_skips (recurring_id, month, user_id) values (:r, :m, :u) on conflict do nothing", "r", id, "m", month, "u", Ctx.user().id()) > 0)
            audit.log("expense.recurring", r.id("storeId"), id, "Kaloi pa pagesë: " + r.str("category") + " për " + MONTH.format(month));
        return Map.of("ok", true);
    }

    @Access(Perm.EXPENSES)
    @DeleteMapping("/{id}")
    public Map<String, Object> remove(@PathVariable UUID id) {
        return once.run(() -> {
            var e = db.one("select * from expenses where id = :id and deleted_at is null", "id", id);
            Ctx.store(e.id("storeId"));
            if (e.get("staffId") != null) Ctx.require(Perm.PAY);
            if (e.get("shiftId") != null) {
                var s = db.one("select closed_at from shifts where id = :s for no key update", "s", e.id("shiftId"));
                if (s.get("closedAt") != null) throw ApiException.conflict("Ky shpenzim është paguar nga një arkë e mbyllur dhe nuk mund të fshihet.");
            }
            if (db.exec("update expenses set deleted_at = now() where id = :id and deleted_at is null", "id", id) == 0) throw ApiException.conflict("Shpenzimi është fshirë tashmë.");
            if (e.get("shiftId") != null) shifts.cash(e.id("shiftId"), "expense", e.num("amount"), "Fshirje: " + e.str("category"), id);
            audit.log("expense.delete", e.id("storeId"), id, e.get("staffId") == null ? "Fshiu shpenzimin " + e.str("category") + ": " + Money.fmt(e.num("amount")) : "Fshiu pagesën «" + e.str("note") + "»");
            return Map.of("ok", true);
        });
    }
}
