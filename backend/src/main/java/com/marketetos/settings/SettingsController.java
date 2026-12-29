package com.marketetos.settings;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import org.springframework.web.multipart.MultipartFile;

import javax.imageio.ImageIO;
import java.io.*;
import java.math.BigDecimal;
import java.nio.ByteBuffer;
import java.util.*;

@RestController
@RequestMapping("/api/settings")
@Transactional
public class SettingsController {
    private final Db db;
    private final Audit audit;

    public SettingsController(Db db, Audit audit) {
        this.db = db;
        this.audit = audit;
    }

    public record Business(@NotBlank @Size(max = 120) String name, String taxNumber, String address, String phone, boolean vatRegistered,
                           @NotNull @DecimalMin("0") @DecimalMax("100") BigDecimal defaultVat, @NotNull @Size(max = 300) String receiptFooter, @Min(1) @Max(180) int expiryAlertDays,
                           @Pattern(regexp = "warn|block|allow") String stockPolicy) {}
    public record Store(@NotBlank @Size(max = 120) String name, String address, String phone, boolean active) {}
    public record Register(@NotNull UUID storeId, @NotBlank @Size(max = 60) String name, boolean active) {}

    @Access(Perm.SETTINGS)
    @PutMapping("/business")
    public Map<String, Object> business(@Valid @RequestBody Business in) {
        db.exec("update businesses set name = :n, tax_number = :t, address = :a, phone = :p, vat_registered = :v, default_vat = :d, receipt_footer = :f, expiry_alert_days = :e, stock_policy = coalesce(:sp, stock_policy) where id = current_business()",
                "n", in.name().trim(), "t", in.taxNumber(), "a", in.address(), "p", in.phone(), "v", in.vatRegistered(), "d", in.defaultVat(), "f", in.receiptFooter(), "e", in.expiryAlertDays(), "sp", in.stockPolicy());
        audit.log("settings.business", null, null, "Ndryshoi cilësimet e biznesit");
        return Map.of("ok", true);
    }

    /** Të dhënat që i duhen faturës tatimore; veç nga «Biznesi», që aplikacioni i vjetër të mos i fshijë. */
    public record Invoice(@Size(max = 160) String legalName, @Size(max = 20) String vatNumber, @Size(max = 80) String bankName, @Size(max = 60) String bankAccount, @Size(max = 200) String vatExemptNote) {}

    @Access(Perm.SETTINGS)
    @PutMapping("/invoice")
    public Map<String, Object> invoice(@Valid @RequestBody Invoice in) {
        db.exec("update businesses set legal_name = nullif(trim(:l), ''), vat_number = :v, bank_name = nullif(trim(:b), ''), bank_account = nullif(trim(:a), ''), vat_exempt_note = nullif(trim(:e), '') where id = current_business()",
                "l", in.legalName(), "v", TaxNumber.vatOrNull(in.vatNumber()), "b", in.bankName(), "a", in.bankAccount(), "e", in.vatExemptNote());
        audit.log("settings.invoice", null, null, "Ndryshoi të dhënat e faturës tatimore");
        return Map.of("ok", true);
    }

    /** E lexon çdo arkë, sepse del në faturë. */
    @Access
    @GetMapping("/logo")
    public Map<String, Object> logo() {
        var out = new HashMap<String, Object>();
        out.put("png", db.one("select logo from businesses where id = current_business()").str("logo"));
        return out;
    }

    /** Ruhet vetëm një foto e vërtetë dhe e vogël: ajo hapet në çdo pajisje të marketit. */
    @Access(Perm.SETTINGS)
    @PostMapping("/logo")
    public Map<String, Object> logo(@RequestParam MultipartFile file) throws IOException {
        byte[] b = file.getBytes();
        if (b.length < 24 || b.length > 100_000 || b[0] != (byte) 0x89 || b[1] != 'P' || b[2] != 'N' || b[3] != 'G') throw ApiException.bad("Logoja nuk është foto e vlefshme.");
        // Madhësia lexohet para se fotoja të hapet.
        var size = ByteBuffer.wrap(b, 16, 8);
        int w = size.getInt(), h = size.getInt();
        boolean good;
        try {
            good = w >= 8 && h >= 8 && w <= 600 && h <= 600 && ImageIO.read(new ByteArrayInputStream(b)) != null;
        } catch (IOException | RuntimeException e) {
            good = false;
        }
        if (!good) throw ApiException.bad("Logoja nuk është foto e vlefshme.");
        db.exec("update businesses set logo = :l where id = current_business()", "l", Base64.getEncoder().encodeToString(b));
        audit.log("settings.logo", null, null, "Ndryshoi logon e faturës");
        return Map.of("ok", true);
    }

    @Access(Perm.SETTINGS)
    @DeleteMapping("/logo")
    public Map<String, Object> noLogo() {
        db.exec("update businesses set logo = null where id = current_business()");
        audit.log("settings.logo", null, null, "Hoqi logon e faturës");
        return Map.of("ok", true);
    }

    @Access(Perm.SETTINGS)
    @GetMapping("/stores")
    public List<Db.Row> stores() { return db.list("select id, name, address, phone, active from stores order by created_at"); }

    @Access(Perm.SETTINGS)
    @PostMapping("/stores")
    public Map<String, Object> addStore(@Valid @RequestBody Store in) {
        if (!Ctx.user().owner()) throw ApiException.forbidden("Vetëm pronari hap pika të reja.");
        UUID id = db.one("insert into stores (name, address, phone) values (:n, :a, :p) returning id", "n", in.name().trim(), "a", in.address(), "p", in.phone()).id("id");
        db.exec("insert into registers (store_id, name) values (:s, 'Arka 1')", "s", id);
        audit.log("store.create", id, id, "Hapi pikën e shitjes " + in.name());
        return Map.of("id", id);
    }

    @Access(Perm.SETTINGS)
    @PutMapping("/stores/{id}")
    public Map<String, Object> editStore(@PathVariable UUID id, @Valid @RequestBody Store in) {
        var old = db.one("select active from stores where id = :id for no key update", "id", id);
        if (old.bool("active") != in.active() && !Ctx.user().owner()) throw ApiException.forbidden("Vetëm pronari mbyll ose rihap një pikë.");
        if (!in.active()) {
            if (db.find("select id from shifts where store_id = :s and closed_at is null", "s", id).isPresent()) throw ApiException.conflict("Mbyllni arkat e kësaj pike fillimisht.");
            if (db.list("select id from stores where active and id <> :s", "s", id).isEmpty()) throw ApiException.conflict("Duhet të mbetet së paku një pikë aktive.");
        }
        db.exec("update stores set name = :n, address = :a, phone = :p, active = :c where id = :id", "n", in.name().trim(), "a", in.address(), "p", in.phone(), "c", in.active(), "id", id);
        audit.log("store.update", id, id, "Ndryshoi pikën e shitjes " + in.name());
        return Map.of("ok", true);
    }

    @Access(Perm.SETTINGS)
    @GetMapping("/registers")
    public List<Db.Row> registers() { return db.list("select r.id, r.store_id, r.name, r.active, s.name as store from registers r join stores s on s.id = r.store_id where r.store_id = any(:s) order by s.created_at, r.name", "s", Ctx.stores(null)); }

    @Access(Perm.SETTINGS)
    @PostMapping("/registers")
    public Map<String, Object> addRegister(@Valid @RequestBody Register in) {
        UUID id = db.one("insert into registers (store_id, name) values (:s, :n) returning id", "s", Ctx.store(in.storeId()), "n", in.name().trim()).id("id");
        audit.log("register.create", in.storeId(), id, "Shtoi arkën " + in.name());
        return Map.of("id", id);
    }

    @Access(Perm.SETTINGS)
    @PutMapping("/registers/{id}")
    public Map<String, Object> editRegister(@PathVariable UUID id, @Valid @RequestBody Register in) {
        var r = db.one("select store_id from registers where id = :id for no key update", "id", id);
        Ctx.store(r.id("storeId"));
        if (!in.active() && db.find("select id from shifts where register_id = :r and closed_at is null", "r", id).isPresent()) throw ApiException.conflict("Mbyllni arkën fillimisht.");
        db.exec("update registers set name = :n, active = :a where id = :id", "n", in.name().trim(), "a", in.active(), "id", id);
        audit.log("register.update", r.id("storeId"), id, "Ndryshoi arkën " + in.name());
        return Map.of("ok", true);
    }

    /** Arkat e hapura, për zgjedhjen «paguaj nga arka». */
    @Access({Perm.SELL, Perm.EXPENSES, Perm.SUPPLY, Perm.SUPPLY_PAY, Perm.CUSTOMERS, Perm.SALES_REFUND})
    @GetMapping("/open-registers")
    public List<Db.Row> openRegisters() {
        return db.list("select r.id, r.name, r.store_id, s.name as store from registers r join stores s on s.id = r.store_id join shifts h on h.register_id = r.id and h.closed_at is null where r.store_id = any(:s) order by s.name, r.name", "s", Ctx.stores(null));
    }
}
