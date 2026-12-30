package com.marketetos.fiscal;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.*;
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
    private final FiscalSender sender;
    private final FiscalService fiscal;
    private final AppProps props;

    public FiscalController(Db db, Audit audit, Atk atk, FiscalSender sender, FiscalService fiscal, AppProps props) {
        this.sender = sender;
        this.fiscal = fiscal;
        this.props = props;
        this.db = db;
        this.audit = audit;
        this.atk = atk;
    }

    public record Branch(@NotNull UUID id, @Min(1) @Max(9_999_999_999L) Long branch, @Size(max = 60) String city) {}
    public record Settings(@NotNull @Pattern(regexp = "off|train|test|live") String mode, @Size(max = 60) String fiscalNo, @Positive Long appId, @NotNull List<@Valid Branch> stores,
                           @Size(max = 160) String legalName, @Pattern(regexp = "[0-9 ]{6,20}", message = "vetëm shifra") String vatNumber) {}
    /** serials: pajisja numëron sipas numrit që i jep serveri; versionet para 1.7.0 nuk e dinë. */
    public record Device(@Min(1) @Max(99) long pos, boolean serials, @NotNull @Pattern(regexp = "train|test|live") String mode, @NotBlank @Size(max = 600) String publicKey, @Size(max = 3000) String csr, @Size(max = 300) String businessName, @Size(max = 300) String verificationCode) {}
    public record Verify(@Min(1) @Max(99) long pos) {}

    @Access(Perm.SETTINGS)
    @PutMapping("/settings")
    public Map<String, Object> settings(@Valid @RequestBody Settings in) {
        if (!in.mode().equals("off") && !in.mode().equals("train")) {
            var biz = db.one("select tax_number, vat_registered, fiscal_app_id from businesses");
            String nui = biz.str("taxNumber");
            if (nui == null || !nui.replaceAll("\\s", "").matches("\\d{6,12}")) throw ApiException.bad("Shkruani fillimisht numrin fiskal (NUI) te «Biznesi».");
            if (in.mode().equals("live")) {
                if (props.fiscalAppId() == null && in.appId() == null && biz.get("fiscalAppId") == null) throw ApiException.bad("Ky server nuk e ka ende kodin e certifikimit nga ATK-ja. Deri atëherë përdorni provën.");
                if (blank(in.legalName())) throw ApiException.bad("Shkruani emrin e tatimpaguesit siç është te certifikata e biznesit.");
                if (biz.bool("vatRegistered") && blank(in.vatNumber())) throw ApiException.bad("Shkruani numrin e TVSH-së.");
            }
        }
        db.exec("update businesses set fiscal_mode = :m, fiscal_no = :n, fiscal_app_id = coalesce(:a, fiscal_app_id), legal_name = coalesce(:l, legal_name), vat_number = coalesce(:v, vat_number) where id = current_business()",
                "m", in.mode(), "n", in.fiscalNo(), "a", in.appId(), "l", blank(in.legalName()) ? null : in.legalName().trim(), "v", blank(in.vatNumber()) ? null : in.vatNumber().trim());
        for (Branch b : in.stores()) {
            Ctx.store(b.id());
            // Certifikata e arkës vlen për numrin e njësisë me të cilin u regjistrua.
            if (db.exec("update stores set fiscal_branch = :b where id = :id and fiscal_branch is distinct from :b", "b", b.branch(), "id", b.id()) > 0
                    && db.exec("update registers set fiscal_key = null, fiscal_mode = null, fiscal_serial = null where store_id = :id and fiscal_key is not null", "id", b.id()) > 0)
                audit.log("settings.fiscal", b.id(), null, "Numri i njësisë ndryshoi: arkat e kësaj pike duhen regjistruar përsëri");
            db.exec("update stores set city = :c where id = :id", "c", b.city(), "id", b.id());
        }
        audit.log("settings.fiscal", null, null, "Kuponi fiskal: " + switch (in.mode()) { case "live" -> "i ndezur"; case "test" -> "në provë"; case "train" -> "në ushtrim, pa ATK"; default -> "i fikur"; });
        return Map.of("ok", true);
    }

    private static boolean blank(String s) { return s == null || s.isBlank(); }

    /** Arkat dhe sa kuponë ka lëshuar sot secila: pajisja e re e vazhdon numrin ditor. */
    @Access({Perm.SELL, Perm.SETTINGS, Perm.SALES_REFUND, Perm.SALES_VOID})
    @GetMapping("/registers")
    public List<Db.Row> registers() {
        return db.list("""
                select r.id, r.name, r.store_id, s.name as store, s.fiscal_branch, s.city, r.fiscal_pos, r.fiscal_mode, r.fiscal_key, r.fiscal_at, r.fiscal_serial,
                  coalesce((select max(c.day_no) from fiscal_coupons c where c.store_id = r.store_id and c.register_id = r.id and c.issued_at >= (now() at time zone :tz)::date::timestamp at time zone :tz), 0) as today_no
                from registers r join stores s on s.id = r.store_id where r.active and r.store_id = any(:s) order by s.created_at, r.name""", "s", Ctx.stores(null), "tz", Range.tz());
    }

    private Db.Row business() {
        var b = db.one("select tax_number, fiscal_mode, fiscal_no, fiscal_app_id from businesses");
        if (props.fiscalAppId() != null) b.put("fiscalAppId", props.fiscalAppId());
        if (b.get("fiscalAppId") == null) throw ApiException.bad("Ky server nuk e ka ende kodin e softuerit (Application ID) që jep ATK-ja.");
        return b;
    }

    /** Hapi i parë i regjistrimit: ATK-ja konfirmon biznesin dhe jep kodin për certifikatën. */
    @Access(Perm.SETTINGS)
    @PostMapping("/registers/{id}/verify")
    public Map<String, String> verify(@PathVariable UUID id, @Valid @RequestBody Verify in) {
        var r = db.one("select r.store_id, s.fiscal_branch from registers r join stores s on s.id = r.store_id where r.id = :id", "id", id);
        Ctx.store(r.id("storeId"));
        var b = business();
        if (b.str("fiscalMode").equals("off")) throw ApiException.bad("Ndizni fillimisht kuponin fiskal.");
        if (b.str("fiscalMode").equals("train")) throw ApiException.bad("Në ushtrim arka nuk regjistrohet te ATK-ja.");
        if (b.str("fiscalNo") == null || b.str("fiscalNo").isBlank()) throw ApiException.bad("Shkruani numrin e fiskalizimit nga EDI.");
        if (r.get("fiscalBranch") == null) throw ApiException.bad("Shkruani fillimisht numrin e njësisë për këtë pikë.");
        return atk.verify(b.str("fiscalMode"), b, r.lng("fiscalBranch"), in.pos());
    }

    @Access(Perm.SETTINGS)
    @PutMapping("/registers/{id}")
    public Map<String, Object> device(@PathVariable UUID id, @Valid @RequestBody Device in) {
        var r = db.one("select r.store_id, r.name, s.fiscal_branch from registers r join stores s on s.id = r.store_id where r.id = :id for no key update of r", "id", id);
        Ctx.store(r.id("storeId"));
        if (!in.serials()) throw ApiException.conflict("Ky version i aplikacionit i numëron kuponët ndryshe. Përditësojeni aplikacionin.");
        boolean train = in.mode().equals("train");
        if (!train && r.get("fiscalBranch") == null) throw ApiException.bad("Shkruani fillimisht numrin e njësisë për këtë pikë.");
        db.one("select id from businesses where id = current_business() for no key update");
        FiscalService.key(in.publicKey());
        if (in.mode().equals("live") && in.csr() == null) throw ApiException.bad("Arka duhet të regjistrohet te ATK-ja.");
        String certificate = train || in.csr() == null ? null : atk.certificate(in.mode(), business(), r.lng("fiscalBranch"), in.pos(), in.businessName(), in.verificationCode(), in.csr());
        // Numrat e mëparshëm mbeten te kuponët, edhe kur një arkë është hequr.
        long serial = db.one("select greatest(coalesce((select max(fiscal_serial) from registers), 0), coalesce((select max(coupon_no / 1000000000) from fiscal_coupons), 0)) + 1 as n").lng("n");
        db.exec("update registers set fiscal_pos = :p, fiscal_mode = :m, fiscal_key = :k, fiscal_at = now(), fiscal_since = coalesce(fiscal_since, case when :m <> 'train' then now() end), fiscal_serial = :s where id = :id", "s", serial, "p", in.pos(), "m", in.mode(), "k", in.publicKey(), "id", id);
        audit.log("settings.fiscal", r.id("storeId"), id, "Regjistroi arkën «" + r.str("name") + "» për kupon fiskal, numri " + in.pos() + (train ? " (ushtrim)" : in.mode().equals("test") ? " (provë)" : ""));
        return certificate == null ? Map.of("ok", true, "serial", serial) : Map.of("ok", true, "serial", serial, "certificate", certificate);
    }

    @Access({Perm.SETTINGS, Perm.REPORTS, Perm.SALES_VOID})
    @GetMapping("/coupons")
    public Map<String, Object> coupons(@RequestParam(required = false) UUID storeId, @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to, @RequestParam(defaultValue = "") String status) {
        Range r = Range.of(from, to);
        Object[] p = {"s", Ctx.stores(storeId), "from", r.from(), "to", r.to(), "tz", Range.tz(), "st", status};
        var out = new LinkedHashMap<String, Object>();
        out.put("totals", db.one("select count(*) filter (where status = 'sent' and mode <> 'train') as sent, count(*) filter (where mode = 'train') as train, count(*) filter (where status = 'pending') as pending, count(*) filter (where status = 'failed') as failed from fiscal_coupons where store_id = any(:s) and " + Range.on("issued_at"), p));
        out.put("missing", db.one("select count(*) as n from sales x where x.store_id = any(:s) and " + Range.on("x.sold_at") + " and " + FiscalService.MISSING, p).get("n"));
        out.put("rows", db.list("select c.id, c.coupon_no, c.type, c.total, c.vat, c.mode, c.issued_at, c.status, c.transaction_no, c.error, c.attempts, c.day_no, c.offline, g.name as register, x.number, x.id as sale_id from fiscal_coupons c join registers g on g.id = c.register_id join sales x on x.id = c.sale_id"
                + " where c.store_id = any(:s) and (:st = '' or c.status = :st) and " + Range.on("c.issued_at") + " order by c.issued_at desc limit 500", p));
        return out;
    }

    @Access({Perm.SETTINGS, Perm.SELL, Perm.SALES_VOID})
    @PostMapping("/coupons/{id}/retry")
    public Map<String, Object> retry(@PathVariable UUID id) {
        var c = db.one("select store_id, coupon_no, mode, status from fiscal_coupons where id = :id for no key update", "id", id);
        Ctx.store(c.id("storeId"));
        if (c.str("status").equals("sent")) return Map.of("ok", true); // ndërkohë e pranoi vetë
        if (c.str("status").equals("replaced")) throw ApiException.conflict("Ky kupon është zëvendësuar me një tjetër.");
        if (c.str("mode").equals("train")) throw ApiException.conflict("Kuponi i ushtrimit nuk dërgohet te ATK-ja. Lëshoni një kupon të ri.");
        db.exec("update fiscal_coupons set status = 'pending', attempts = 0, next_try = now() where id = :id", "id", id);
        sender.wake(c.str("mode"));
        audit.log("fiscal.retry", c.id("storeId"), id, "Kërkoi ridërgimin e kuponit fiskal " + c.get("couponNo"));
        return Map.of("ok", true);
    }

    /** Arka e thërret menjëherë pas shitjes, para se të printojë. Pa transaksion: databaza nuk e pret ATK-në. */
    @Access({Perm.SELL, Perm.SALES_REFUND, Perm.SALES_VOID})
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    @PostMapping("/coupons/{id}/send")
    public Map<String, Object> sendNow(@PathVariable UUID id) { return sender.now(id); }

    @Access({Perm.SELL, Perm.SALES_REFUND, Perm.SALES_VOID, Perm.SETTINGS})
    @GetMapping("/waiting")
    public Map<String, Object> waiting(@RequestParam UUID storeId) {
        return sender.waiting(new UUID[]{Ctx.store(storeId)}, db.one("select fiscal_mode from businesses").str("fiscalMode"));
    }

    public record Paper(Boolean printed) {}

    /** Kuponi u printua për herë të parë më vonë: tjetri është kopje. printed = false: letra nuk doli, tjetri është ende origjinali. */
    @Access({Perm.SELL, Perm.SALES_VIEW, Perm.SALES_REFUND, Perm.SALES_VOID})
    @PostMapping("/coupons/{id}/printed")
    public Map<String, Object> printed(@PathVariable UUID id, @RequestBody(required = false) Paper in) {
        Ctx.store(db.one("update fiscal_coupons set printed = :p where id = :id returning store_id", "id", id, "p", in == null || !Boolean.FALSE.equals(in.printed())).id("storeId"));
        return Map.of("ok", true);
    }

    /** Kupon i ri për një shitje që ka mbetur pa kupon, ose të cilit ATK-ja nuk ia pranoi të parin. */
    @Access({Perm.SALES_VOID, Perm.SETTINGS})
    @PostMapping("/sales/{id}/coupon")
    public Map<String, Object> again(@PathVariable UUID id, @Valid @RequestBody FiscalService.Coupon in) {
        var s = db.one("select store_id, number, total, status, doc from sales where id = :id for no key update", "id", id);
        Ctx.store(s.id("storeId"));
        if (db.find("select id from fiscal_coupons where id = :id", "id", in.id()).isPresent()) return Map.of("ok", true);
        if (s.get("doc") != null) throw ApiException.conflict("Kjo shitje ka faturë tatimore, prandaj nuk ka kupon fiskal.");
        if (!s.str("status").equals("completed") || db.find("select id from returns where sale_id = :id", "id", id).isPresent()) throw ApiException.conflict("Shitja është anuluar ose ka kthime.");
        if (db.find("select c.id from fiscal_coupons c where c.sale_id = :id and c.type = 1 and c.status in ('pending','sent') and" + FiscalService.COUNTS, "id", id).isPresent()) throw ApiException.conflict("Kjo shitje e ka kuponin.");
        FiscalSender.still(db, id);
        db.exec("update fiscal_coupons c set status = 'replaced' where c.sale_id = :id and (c.status = 'failed' or c.type = 1 and not" + FiscalService.COUNTS + ")", "id", id);
        fiscal.keep(in, FiscalService.SALE, s.id("storeId"), id, null, s.num("total"), false);
        audit.log("fiscal.again", s.id("storeId"), id, "Lëshoi kupon fiskal të ri " + in.no() + " për shitjen #" + s.get("number"));
        return Map.of("ok", true);
    }

    public record Export(@NotNull @Pattern(regexp = "coupons|waiting|log") String part, @NotNull LocalDate from, @NotNull LocalDate to) {}

    /** Të dhënat që i jepen ATK-së kur ajo i kërkon. Çdo nxjerrje shënohet. */
    @Access(Perm.SETTINGS)
    @PostMapping("/export")
    public Map<String, Object> export(@Valid @RequestBody Export in) {
        Range r = Range.of(in.from(), in.to());
        Object[] p = {"s", Ctx.stores(null), "from", r.from(), "to", r.to(), "tz", Range.tz()};
        String coupons = """
                select c.issued_at, st.name as store, g.name as register, c.branch, c.pos, c.coupon_no, c.day_no, c.type, c.reference_no, c.verification_no, c.total, c.vat, c.status, c.offline, c.attempts, c.sent_at, c.transaction_no, c.error, x.number as sale,
                  (select u.full_name from users u where u.id = case when c.type = 2 then x.voided_by when c.type = 3 then (select r.user_id from returns r where r.id = c.return_id) else x.user_id end) as operator, c.mode""";
        String from = " from fiscal_coupons c join registers g on g.id = c.register_id join stores st on st.id = c.store_id join sales x on x.id = c.sale_id where c.store_id = any(:s)";
        List<Db.Row> rows = switch (in.part()) {
            case "coupons" -> db.list(coupons + from + " and " + Range.on("c.issued_at") + " order by c.issued_at, c.coupon_no limit 50000", p);
            case "waiting" -> db.list(coupons + ", c.details, c.signature" + from + " and c.status in ('pending','failed') order by c.issued_at, c.coupon_no limit 50000", p);
            default -> {
                var all = new ArrayList<>(audit.open(db.list("select a.created_at as at, a.user_name, a.action, a.summary, a.seal_no, a.seal from audit_log a where (a.store_id is null or a.store_id = any(:s)) and " + Range.on("a.created_at") + " order by a.id limit 50000", p)));
                all.addAll(db.list("select l.at, 'MarketetOS' as user_name, 'atk.' || l.kind as action, concat_ws(', ', 'kuponi ' || c.coupon_no, c.total || ' €', l.detail) as summary from fiscal_log l left join fiscal_coupons c on c.id = l.coupon_id where " + Range.on("l.at") + " order by l.id limit 50000", p));
                all.addAll(db.list("select x.sold_at as at, u.full_name as user_name, 'sale' as action, 'Shitja #' || x.number || ', ' || x.total || ' €' || case when x.offline then ', pa internet' else '' end as summary from sales x join users u on u.id = x.user_id where x.store_id = any(:s) and " + Range.on("x.sold_at") + " order by x.sold_at limit 50000", p));
                all.sort(Comparator.comparing(x -> x.time("at")));
                yield all;
            }
        };
        audit.log("fiscal.export", null, null, "Nxori të dhënat për ATK-në (" + switch (in.part()) { case "coupons" -> "kuponët"; case "waiting" -> "kuponët e padërguar"; default -> "veprimet"; } + "), " + in.from() + " deri " + in.to());
        var out = new LinkedHashMap<String, Object>();
        out.put("business", db.one("select coalesce(legal_name, name) as name, tax_number, vat_number from businesses"));
        out.put("app", software());
        out.put("rows", rows);
        return out;
    }

    private Map<String, Object> software() {
        var out = new LinkedHashMap<String, Object>();
        out.put("version", props.version());
        out.put("id", props.fiscalAppId());
        out.put("developer", props.fiscalDeveloper());
        return out;
    }
}
