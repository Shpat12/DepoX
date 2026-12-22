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
                          @NotNull @Pattern(regexp = "cash|till|card|bank") String method, UUID registerId, LocalDate spentOn, String note) {}

    @Access(Perm.EXPENSES)
    @GetMapping
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        return db.list("""
                select e.id, e.category, e.amount, e.method, e.spent_on, e.note, s.name as store, u.full_name as user_name from expenses e
                join stores s on s.id = e.store_id join users u on u.id = e.user_id
                where e.store_id = any(:s) and e.deleted_at is null and e.spent_on between :from and :to order by e.spent_on desc, e.created_at desc limit 1000""",
                "s", Ctx.stores(storeId), "from", r.from(), "to", r.to());
    }

    @Access(Perm.EXPENSES)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Expense in) {
        Ctx.store(in.storeId());
        if (db.find("select id from expenses where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        UUID shift = null;
        if (in.method().equals("till")) {
            shift = shifts.requireOpen(in.registerId());
            if (!db.one("select store_id from shifts where id = :s", "s", shift).id("storeId").equals(in.storeId())) throw ApiException.bad("Arka i takon një pike tjetër.");
        }
        db.exec("insert into expenses (id, store_id, category, amount, method, shift_id, spent_on, note, user_id) values (:id, :s, :c, :a, :m, :sh, :d, :n, :u)",
                "id", in.id(), "s", in.storeId(), "c", in.category().trim(), "a", in.amount(), "m", in.method(), "sh", shift,
                "d", in.spentOn() == null || shift != null ? Range.day(Once.at()) : in.spentOn(), "n", in.note(), "u", Ctx.user().id());
        if (shift != null) shifts.cash(shift, "expense", in.amount().negate(), in.category(), in.id());
        audit.log("expense.create", in.storeId(), in.id(), "Shpenzim " + in.category() + ": " + Money.fmt(in.amount()));
        return Map.of("id", in.id());
    }

    @Access(Perm.EXPENSES)
    @DeleteMapping("/{id}")
    public Map<String, Object> remove(@PathVariable UUID id) {
        return once.run(() -> {
            var e = db.one("select * from expenses where id = :id and deleted_at is null", "id", id);
            Ctx.store(e.id("storeId"));
            if (e.get("shiftId") != null) {
                var s = db.one("select closed_at from shifts where id = :s for update", "s", e.id("shiftId"));
                if (s.get("closedAt") != null) throw ApiException.conflict("Ky shpenzim është paguar nga një arkë e mbyllur dhe nuk mund të fshihet.");
            }
            if (db.exec("update expenses set deleted_at = now() where id = :id and deleted_at is null", "id", id) == 0) throw ApiException.conflict("Shpenzimi është fshirë tashmë.");
            if (e.get("shiftId") != null) shifts.cash(e.id("shiftId"), "expense", e.num("amount"), "Fshirje: " + e.str("category"), id);
            audit.log("expense.delete", e.id("storeId"), id, "Fshiu shpenzimin " + e.str("category") + ": " + Money.fmt(e.num("amount")));
            return Map.of("ok", true);
        });
    }
}
