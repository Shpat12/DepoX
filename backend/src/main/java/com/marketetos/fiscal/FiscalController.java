package com.marketetos.fiscal;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api/fiscal")
@Transactional
public class FiscalController {
    private final Db db;
    private final Audit audit;
    private final Atk atk;

    public FiscalController(Db db, Audit audit, Atk atk) {
        this.db = db;
        this.audit = audit;
        this.atk = atk;
    }

    public record Branch(@NotNull UUID id, @Min(1) @Max(99) Long branch, @Size(max = 60) String city) {}
    public record Settings(@NotNull @Pattern(regexp = "off|test|live") String mode, @Size(max = 60) String fiscalNo, @Positive Long appId, @NotNull List<@Valid Branch> stores) {}
    public record Device(@Min(1) @Max(99) long pos, @NotNull @Pattern(regexp = "test|live") String mode, @NotBlank @Size(max = 600) String publicKey, @Size(max = 3000) String csr, @Size(max = 300) String businessName, @Size(max = 300) String verificationCode) {}
    public record Verify(@Min(1) @Max(99) long pos) {}

    @Access(Perm.SETTINGS)
    @PutMapping("/settings")
    public Map<String, Object> settings(@Valid @RequestBody Settings in) {
        if (!in.mode().equals("off")) {
            String nui = db.one("select tax_number from businesses").str("taxNumber");
            if (nui == null || !nui.replaceAll("\\s", "").matches("\\d{6,12}")) throw ApiException.bad("Shkruani fillimisht numrin fiskal (NUI) te «Biznesi».");
            if (in.appId() == null) throw ApiException.bad("Shkruani numrin e aplikacionit (Application ID) që jep ATK-ja.");
        }
        db.exec("update businesses set fiscal_mode = :m, fiscal_no = :n, fiscal_app_id = :a where id = current_business()", "m", in.mode(), "n", in.fiscalNo(), "a", in.appId());
        for (Branch b : in.stores()) db.exec("update stores set fiscal_branch = :b, city = :c where id = :id", "b", b.branch(), "c", b.city(), "id", Ctx.store(b.id()));
        audit.log("settings.fiscal", null, null, "Kuponi fiskal: " + switch (in.mode()) { case "live" -> "i ndezur"; case "test" -> "në provë"; default -> "i fikur"; });
        return Map.of("ok", true);
    }

    /** Arkat dhe radha e fundit e përdorur në biznes: një pajisje e rregulluar nga e para nuk përsërit asnjë numër. */
    @Access({Perm.SELL, Perm.SETTINGS, Perm.SALES_REFUND, Perm.SALES_VOID})
    @GetMapping("/registers")
    public List<Db.Row> registers() {
        return db.list("""
                select r.id, r.name, r.store_id, s.name as store, s.fiscal_branch, s.city, r.fiscal_pos, r.fiscal_mode, r.fiscal_key, r.fiscal_at,
                  coalesce((select max(c.coupon_no / 10000) from fiscal_coupons c where c.mode = b.fiscal_mode), 0) as last_seq
                from registers r join stores s on s.id = r.store_id cross join businesses b where r.active and r.store_id = any(:s) order by s.created_at, r.name""", "s", Ctx.stores(null));
    }

    private Db.Row business() { return db.one("select tax_number, fiscal_mode, fiscal_no, fiscal_app_id from businesses"); }

    /** Hapi i parë i regjistrimit: ATK-ja konfirmon biznesin dhe jep kodin për certifikatën. */
    @Access(Perm.SETTINGS)
    @PostMapping("/registers/{id}/verify")
    public Map<String, String> verify(@PathVariable UUID id, @Valid @RequestBody Verify in) {
        var r = db.one("select r.store_id, s.fiscal_branch from registers r join stores s on s.id = r.store_id where r.id = :id", "id", id);
        Ctx.store(r.id("storeId"));
        var b = business();
        if (b.str("fiscalMode").equals("off")) throw ApiException.bad("Ndizni fillimisht kuponin fiskal.");
        if (b.str("fiscalNo") == null || b.str("fiscalNo").isBlank()) throw ApiException.bad("Shkruani numrin e fiskalizimit nga EDI.");
        if (r.get("fiscalBranch") == null) throw ApiException.bad("Shkruani fillimisht numrin e degës për këtë pikë.");
        return atk.verify(b.str("fiscalMode"), b, r.lng("fiscalBranch"), in.pos());
    }

    @Access(Perm.SETTINGS)
    @PutMapping("/registers/{id}")
    public Map<String, Object> device(@PathVariable UUID id, @Valid @RequestBody Device in) {
        var r = db.one("select r.store_id, r.name, s.fiscal_branch from registers r join stores s on s.id = r.store_id where r.id = :id for no key update of r", "id", id);
        Ctx.store(r.id("storeId"));
        if (r.get("fiscalBranch") == null) throw ApiException.bad("Shkruani fillimisht numrin e degës për këtë pikë.");
        FiscalService.key(in.publicKey());
        if (in.mode().equals("live") && in.csr() == null) throw ApiException.bad("Arka duhet të regjistrohet te ATK-ja.");
        String certificate = in.csr() == null ? null : atk.certificate(in.mode(), business(), r.lng("fiscalBranch"), in.pos(), in.businessName(), in.verificationCode(), in.csr());
        db.exec("update registers set fiscal_pos = :p, fiscal_mode = :m, fiscal_key = :k, fiscal_at = now() where id = :id", "p", in.pos(), "m", in.mode(), "k", in.publicKey(), "id", id);
        audit.log("settings.fiscal", r.id("storeId"), id, "Regjistroi arkën «" + r.str("name") + "» për kupon fiskal, numri " + in.pos() + (in.mode().equals("test") ? " (provë)" : ""));
        return certificate == null ? Map.of("ok", true) : Map.of("ok", true, "certificate", certificate);
    }

    @Access({Perm.SETTINGS, Perm.REPORTS})
    @GetMapping("/coupons")
    public Map<String, Object> coupons(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to, @RequestParam(defaultValue = "") String status) {
        Range r = Range.of(from, to);
        Object[] p = {"s", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz(), "st", status};
        var out = new LinkedHashMap<String, Object>();
        out.put("totals", db.one("select count(*) filter (where status = 'sent') as sent, count(*) filter (where status = 'pending') as pending, count(*) filter (where status = 'failed') as failed from fiscal_coupons where store_id = any(:s) and " + Range.on("issued_at"), p));
        // Vetëm që kur pika lëshon kuponë: shitjet e mëparshme nuk janë mungesë.
        out.put("missing", db.one("select count(*) as n from sales x where x.store_id = any(:s) and " + Range.on("x.sold_at") + " and x.sold_at >= least((select min(fiscal_at) from registers g where g.store_id = x.store_id), (select min(issued_at) from fiscal_coupons c where c.store_id = x.store_id))"
                + " and not exists (select from fiscal_coupons c where c.sale_id = x.id and c.type = 1)", p).get("n"));
        out.put("rows", db.list("select c.id, c.coupon_no, c.type, c.total, c.vat, c.mode, c.issued_at, c.status, c.transaction_no, c.error, c.attempts, g.name as register, x.number, x.id as sale_id from fiscal_coupons c join registers g on g.id = c.register_id join sales x on x.id = c.sale_id"
                + " where c.store_id = any(:s) and (:st = '' or c.status = :st) and " + Range.on("c.issued_at") + " order by c.issued_at desc limit 500", p));
        return out;
    }

    @Access(Perm.SETTINGS)
    @PostMapping("/coupons/{id}/retry")
    public Map<String, Object> retry(@PathVariable UUID id) {
        var c = db.one("update fiscal_coupons set status = 'pending', attempts = 0, next_try = now() where id = :id and status <> 'sent' returning store_id, coupon_no", "id", id);
        Ctx.store(c.id("storeId"));
        audit.log("fiscal.retry", c.id("storeId"), id, "Kërkoi ridërgimin e kuponit fiskal " + c.get("couponNo"));
        return Map.of("ok", true);
    }
}
