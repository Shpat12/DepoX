package com.marketetos.customers;

import com.marketetos.core.*;
import com.marketetos.pos.SaleService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.Duration;
import java.time.Instant;
import java.util.*;

/** Klientët dhe distributorët nga programi i vjetër ose fletorja, bashkë me borxhin. Kush ekziston me të njëjtin emër nuk preket. */
@RestController
@RequestMapping("/api/people-import")
@Transactional
public class PeopleImportController {
    private final Db db;
    private final Once once;
    private final Audit audit;
    private final SaleService sales;

    public PeopleImportController(Db db, Once once, Audit audit, SaleService sales) {
        this.db = db;
        this.once = once;
        this.audit = audit;
        this.sales = sales;
    }

    public record Row(@NotBlank @Size(max = 120) String name, @Size(max = 60) String phone, @Size(max = 300) String note, @Size(max = 120) String contact, @Size(max = 200) String address, @Size(max = 20) String taxNumber, @Size(max = 20) String vatNumber,
                      @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal debt, @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal creditLimit) {}
    /** storeId: pika së cilës i takon borxhi te distributorët. */
    public record Import(@NotNull @Pattern(regexp = "customers|suppliers") String kind, @NotNull UUID storeId, @NotEmpty @Size(max = 5000, message = "më së shumti 5.000 rreshta") List<@NotNull @Valid Row> rows) {}

    private static void need(String kind) { Ctx.require(kind.equals("customers") ? Perm.CUSTOMERS : Perm.SUPPLY); }
    private static String key(String name) { return name.trim().toLowerCase().replaceAll("\\s+", " "); }

    @Access({Perm.CUSTOMERS, Perm.SUPPLY})
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody Import in) {
        need(in.kind());
        return once.run(() -> {
            UUID store = Ctx.store(in.storeId());
            boolean customers = in.kind().equals("customers");
            UUID run = db.one("insert into people_imports (kind, user_id) values (:k, :u) returning id", "k", in.kind(), "u", Ctx.user().id()).id("id");
            var known = new HashSet<String>();
            db.list("select name from " + in.kind() + " where active").forEach(r -> known.add(key(r.str("name"))));
            // I njëjti NUI është i njëjti biznes, edhe kur emri shkruhet ndryshe.
            if (customers) db.list("select tax_number from customers where active and company and tax_number is not null").forEach(r -> known.add(r.str("taxNumber")));
            int created = 0, skipped = 0;
            BigDecimal total = Money.ZERO;
            for (Row r : in.rows()) {
                if (!known.add(key(r.name()))) {
                    skipped++;
                    continue;
                }
                String nui = customers ? TaxNumber.nuiOrNull(r.taxNumber()) : null;
                if (nui != null && !known.add(nui)) {
                    skipped++;
                    continue;
                }
                BigDecimal debt = Money.round(Money.nz(r.debt()));
                if (customers) {
                    UUID id = db.one("insert into customers (name, phone, note, credit_limit, import_id, company, tax_number, vat_number, address) values (:n, :p, :o, :l, :i, :c, :t, :v, :a) returning id", "c", nui != null, "t", nui, "v", TaxNumber.vatOrNull(r.vatNumber()), "a", r.address(),
                            "n", r.name().trim(), "p", r.phone(), "o", r.note(), "l", r.creditLimit(), "i", run).id("id");
                    if (debt.signum() > 0) sales.ledger(id, "opening", debt, null, "Borxhi i mëparshëm");
                } else {
                    UUID id = db.one("insert into suppliers (name, contact, phone, tax_number, vat_number, address, note, import_id) values (:n, :c, :p, :t, :v, :a, :o, :i) returning id",
                            "n", r.name().trim(), "c", r.contact(), "p", r.phone(), "t", r.taxNumber(), "v", r.vatNumber(), "a", r.address(), "o", r.note(), "i", run).id("id");
                    if (debt.signum() > 0)
                        db.exec("insert into purchases (id, store_id, supplier_id, number, invoice_number, invoice_date, total, note, created_by, opening) values (gen_random_uuid(), :s, :u, :n, 'Borxhi i mëparshëm', :d, :t, 'Nga importi', :b, true)",
                                "s", store, "u", id, "n", db.one("update stores set last_doc_no = last_doc_no + 1 where id = :s returning last_doc_no", "s", store).lng("lastDocNo"), "d", Range.today(), "t", debt, "b", Ctx.user().id());
                }
                created++;
                total = total.add(debt);
            }
            db.exec("update people_imports set created = :c, debt = :d where id = :id", "c", created, "d", total, "id", run);
            audit.log(customers ? "customer.import" : "supplier.import", store, run, "Import: " + created + (customers ? " klientë" : " distributorë") + ", borxhi " + Money.fmt(total) + (skipped > 0 ? ", " + skipped + " ekzistonin" : ""));
            return Map.of("id", run, "created", created, "skipped", skipped, "debt", total);
        });
    }

    @Access({Perm.CUSTOMERS, Perm.SUPPLY})
    @GetMapping
    public List<Db.Row> recent(@RequestParam @Pattern(regexp = "customers|suppliers") String kind) {
        need(kind);
        return db.list("select i.id, i.created, i.debt, i.created_at, i.undone_at, u.full_name as user_name, i.undone_at is null and i.created_at > now() - interval '7 days' as can_undo from people_imports i join users u on u.id = i.user_id where i.kind = :k order by i.created_at desc limit 10", "k", kind);
    }

    /** Hiqen vetëm ata që nuk janë përdorur pas importit. */
    @Access({Perm.CUSTOMERS, Perm.SUPPLY})
    @PostMapping("/{id}/undo")
    public Map<String, Object> undo(@PathVariable UUID id) {
        return once.run(() -> {
            var run = db.one("select * from people_imports where id = :id for no key update", "id", id);
            need(run.str("kind"));
            if (run.get("undoneAt") != null) throw ApiException.conflict("Ky import është kthyer tashmë.");
            if (run.time("createdAt").isBefore(Instant.now().minus(Duration.ofDays(7)))) throw ApiException.conflict("Importi kthehet mbrapsht vetëm brenda 7 ditësh.");
            boolean customers = run.str("kind").equals("customers");
            int removed = 0, kept = 0;
            for (var x : db.list("select id from " + run.str("kind") + " where import_id = :i and active order by id for no key update", "i", id)) {
                UUID who = x.id("id");
                boolean used = customers ? db.find("select 1 as x from customer_ledger where customer_id = :c and type <> 'opening' limit 1", "c", who).isPresent()
                        : db.find("select 1 as x from purchases where supplier_id = :c and (not opening or paid > 0) union all select 1 from purchase_orders where supplier_id = :c union all select 1 from supplier_returns where supplier_id = :c limit 1", "c", who).isPresent();
                if (used) {
                    kept++;
                    continue;
                }
                if (customers) {
                    BigDecimal debt = sales.balance(who);
                    if (debt.signum() != 0) sales.ledger(who, "opening", debt.negate(), null, "Importi u kthye mbrapsht");
                } else db.exec("update purchases set total = 0, note = 'Importi u kthye mbrapsht' where supplier_id = :c and opening", "c", who);
                db.exec("update " + run.str("kind") + " set active = false where id = :c", "c", who);
                removed++;
            }
            db.exec("update people_imports set undone_at = now() where id = :id", "id", id);
            audit.log(customers ? "customer.import.undo" : "supplier.import.undo", null, id, "Ktheu importin mbrapsht: " + removed + " u hoqën" + (kept > 0 ? ", " + kept + " mbetën sepse janë përdorur" : ""));
            return Map.of("removed", removed, "kept", kept);
        });
    }
}
