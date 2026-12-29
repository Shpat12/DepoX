package com.marketetos.supply;

import com.marketetos.core.*;
import com.marketetos.pos.ShiftService;
import com.marketetos.stock.StockService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

/** Malli që i kthehet distributorit: stoku ulet, dhe vlera zbritet nga borxhi ose merret me para. */
@RestController
@RequestMapping("/api/supply/returns")
@Transactional
public class ReturnController {
    private final Db db;
    private final Audit audit;
    private final StockService stock;
    private final ShiftService shifts;
    private final SupplierDebt debt;

    public ReturnController(Db db, Audit audit, StockService stock, ShiftService shifts, SupplierDebt debt) {
        this.db = db;
        this.audit = audit;
        this.stock = stock;
        this.shifts = shifts;
        this.debt = debt;
    }

    public record Item(@NotNull UUID productId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty, @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 4) BigDecimal unitCost, LocalDate expiryDate) {}
    /** fromDebt: sa zbritet nga borxhi. Pjesa tjetër u kthye me para sipas method. */
    public record Return(@NotNull UUID id, @NotNull UUID storeId, @NotNull UUID supplierId, @NotEmpty @Size(max = 500) List<@NotNull @Valid Item> items, @Size(max = 300) String reason,
                         @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal fromDebt, @Pattern(regexp = "cash|till|card|bank") String method, UUID registerId) {}

    @Access(Perm.SUPPLY)
    @GetMapping
    public List<Db.Row> list(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        return db.list("select r.id, r.number, r.total, r.from_debt, r.method, r.reason, r.created_at, s.name as supplier, st.name as store, u.full_name as user_name, (select count(*) from supplier_return_items i where i.return_id = r.id) as items"
                        + " from supplier_returns r join suppliers s on s.id = r.supplier_id join stores st on st.id = r.store_id join users u on u.id = r.user_id where r.store_id = any(:s) and " + Range.on("r.created_at") + " order by r.created_at desc limit 500",
                "s", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz());
    }

    @Access(Perm.SUPPLY)
    @GetMapping("/{id}")
    public Map<String, Object> one(@PathVariable UUID id) {
        var r = db.one("""
                select r.id, r.store_id, r.number, r.total, r.from_debt, r.method, r.reason, r.created_at, s.name as supplier, st.name as store, u.full_name as user_name from supplier_returns r
                join suppliers s on s.id = r.supplier_id join stores st on st.id = r.store_id join users u on u.id = r.user_id where r.id = :id""", "id", id);
        Ctx.store(r.id("storeId"));
        var out = new LinkedHashMap<String, Object>(r);
        out.put("items", db.list("select i.product_id, p.name, p.unit, i.qty, i.unit_cost, i.total from supplier_return_items i join products p on p.id = i.product_id where i.return_id = :id order by p.name", "id", id));
        return out;
    }

    @Access(Perm.SUPPLY)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Return in) {
        Ctx.store(in.storeId());
        if (db.find("select id from supplier_returns where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        BigDecimal total = in.items().stream().map(i -> Money.round(i.qty().multiply(i.unitCost()))).reduce(Money.ZERO, BigDecimal::add), fromDebt = Money.round(Money.nz(in.fromDebt())), back = total.subtract(fromDebt);
        if (back.signum() < 0) throw ApiException.bad("Nga borxhi nuk mund të zbritet më shumë se vlera e mallit.");
        if (back.signum() > 0 && in.method() == null) throw ApiException.bad("Zgjidhni si u kthyen paratë.");
        // Arka kyçet e para, me të njëjtin rend si te shitjet dhe pranimi.
        UUID shift = back.signum() > 0 && in.method().equals("till") ? shifts.requireOpen(in.registerId()) : null;
        if (shift != null && !db.one("select store_id from shifts where id = :s", "s", shift).id("storeId").equals(in.storeId())) throw ApiException.bad("Arka i takon një pike tjetër.");
        var supplier = db.one("select name from suppliers where id = :s", "s", in.supplierId());
        long no = db.one("update stores set last_doc_no = last_doc_no + 1 where id = :s returning last_doc_no", "s", in.storeId()).lng("lastDocNo");
        db.exec("insert into supplier_returns (id, store_id, supplier_id, number, total, from_debt, method, shift_id, reason, user_id, created_at) values (:id, :s, :u, :n, :t, :d, :m, :sh, :r, :b, :at)",
                "id", in.id(), "s", in.storeId(), "u", in.supplierId(), "n", no, "t", total, "d", fromDebt, "m", back.signum() > 0 ? in.method() : null, "sh", shift, "r", in.reason() == null || in.reason().isBlank() ? null : in.reason().trim(), "b", Ctx.user().id(), "at", Once.at());
        for (Item i : in.items().stream().sorted(Comparator.comparing(Item::productId)).toList()) {
            BigDecimal rate = db.one("select case when b.vat_registered then p.vat_rate else 0 end as r from products p cross join businesses b where p.id = :p", "p", i.productId()).num("r");
            db.exec("insert into supplier_return_items (return_id, product_id, qty, unit_cost, total, vat_rate) values (:id, :p, :q, :c, :t, :v)", "id", in.id(), "p", i.productId(), "q", i.qty(), "c", i.unitCost(), "t", Money.round(i.qty().multiply(i.unitCost())), "v", rate);
            stock.move(in.storeId(), i.productId(), "supplier_return", i.qty().negate(), i.unitCost(), in.id(), supplier.str("name"), Once.at(), i.expiryDate());
        }
        if (fromDebt.signum() > 0) {
            BigDecimal left = debt.cover(in.supplierId(), null, fromDebt);
            if (left.signum() > 0) throw ApiException.conflict("Borxhi te " + supplier.str("name") + " është vetëm " + Money.fmt(fromDebt.subtract(left)) + ". Pjesa tjetër duhet të kthehet me para.");
            db.exec("insert into supplier_payments (id, supplier_id, store_id, amount, method, note, user_id, paid_at) values (gen_random_uuid(), :s, :st, :a, 'return', :n, :u, :at)",
                    "s", in.supplierId(), "st", in.storeId(), "a", fromDebt, "n", "Kthimi #" + no, "u", Ctx.user().id(), "at", Once.at());
        }
        if (shift != null) shifts.cash(shift, "supplier_payment", back, "Kthim malli: " + supplier.str("name"), in.id());
        audit.log("purchase.return", in.storeId(), in.id(), "Ktheu mall te " + supplier.str("name") + ": " + in.items().size() + " produkte, " + Money.fmt(total)
                + (fromDebt.signum() > 0 ? ", nga borxhi " + Money.fmt(fromDebt) : "") + (back.signum() > 0 ? ", me para " + Money.fmt(back) : ""));
        return Map.of("id", in.id(), "number", no, "total", total);
    }
}
