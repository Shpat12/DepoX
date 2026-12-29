package com.marketetos.auth;

import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.web.bind.annotation.*;

import java.time.Instant;
import java.util.*;

/** Punon jashtë transaksioneve të marketit, sepse para kyçjes ende nuk dihet marketi. */
@RestController
@RequestMapping("/api/auth")
public class AuthController {
    /** Kufi i përgjithshëm për llogari, kundër tentimeve nga shumë vende njëherësh; ai i zakonshmi është te {@link LoginGuard}. */
    private static final int MAX_FAILS = 50;
    private final Db db;
    private final Audit audit;
    private final Once once;
    private final AppProps props;
    private final SessionService sessions;
    private final PasswordEncoder encoder;
    private final Passwords passwords;
    private final LoginGuard guard;
    private final Reauth reauth;
    private final Factors factors;
    private final MailService mail;
    private final String dummyHash;

    AuthController(Db db, SessionService sessions, PasswordEncoder encoder, Passwords passwords, LoginGuard guard, Reauth reauth, Factors factors, MailService mail, Audit audit, Once once, AppProps props) {
        this.props = props;
        this.db = db;
        this.audit = audit;
        this.once = once;
        this.sessions = sessions;
        this.encoder = encoder;
        this.passwords = passwords;
        this.guard = guard;
        this.reauth = reauth;
        this.factors = factors;
        this.mail = mail;
        this.dummyHash = encoder.encode("x");
    }

    /** device: shenja e pajisjes së besuar; trust: mos e kërko kodin këtu për 30 ditë. */
    public record Login(@NotBlank @Size(max = 60) String username, @NotBlank @Size(max = 72) String password, @Size(max = 20) String code, @Size(max = 80) String ticket, @Size(max = 80) String device, Boolean trust, @Size(max = 60) String where) {}
    public record Entered(@Size(max = 60) String where) {}
    public record Confirm(@NotBlank @Size(max = 20) String code) {}
    public record Secret(@NotBlank @Size(max = 72) String password, @Size(max = 20) String code, @Size(max = 80) String ticket) {}
    public record Email(@NotBlank @Size(max = 72) String password, @Size(max = 20) String code, @Size(max = 80) String ticket,
                        @NotNull @Size(max = 254) @Pattern(regexp = MailService.ADDRESS, message = "nuk duket si adresë email-i") String email) {}
    public record EmailCode(@NotBlank @Size(max = 80) String ticket, @NotBlank @Size(max = 20) String code) {}
    public record ChangePassword(@NotBlank @Size(max = 72) String current, @NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String next) {}

    /** Vetëm fjalëkalimi; hapi i dytë kontrollohet nga thirrësi. */
    private Db.Row password(Login in, HttpServletRequest req) {
        String ip = req.getRemoteAddr(), name = in.username().trim();
        boolean blocked = guard.attempt(ip, name);
        var found = db.find("""
                select u.id, u.business_id, u.username, u.full_name, u.password_hash, u.active, u.locked_until, u.totp_secret, u.email, u.temp_until, b.status
                from users u left join businesses b on b.id = u.business_id where lower(u.username) = lower(:n)""", "n", name);
        if (blocked) {
            found.filter(u -> u.id("businessId") != null).ifPresent(u -> audit.log(u.id("businessId"), u.id("id"), u.str("fullName"), "staff.locked", u.id("id"), "Kyçja te llogaria «" + u.str("username") + "» u bllokua për 10 minuta pas shumë fjalëkalimeve të gabuara nga " + ip));
            throw LoginGuard.locked();
        }
        boolean locked = found.map(u -> u.time("lockedUntil")).filter(t -> t.isAfter(Instant.now())).isPresent();
        // Krahasimi bëhet gjithmonë, që koha e përgjigjes të mos tregojë nëse përdoruesi ekziston.
        boolean ok = encoder.matches(in.password(), found.map(u -> u.str("passwordHash")).orElse(dummyHash));
        if (locked) throw LoginGuard.locked();
        if (found.isEmpty() || !ok) {
            found.ifPresent(u -> db.exec("""
                    update users set failed_logins = case when failed_logins + 1 >= :m then 0 else failed_logins + 1 end,
                      locked_until = case when failed_logins + 1 >= :m then now() + interval '10 minutes' else locked_until end
                    where id = :id""", "m", MAX_FAILS, "id", u.id("id")));
            throw new ApiException(401, "bad_credentials", "Përdoruesi ose fjalëkalimi është i gabuar.");
        }
        return found.get();
    }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/login")
    public Map<String, Object> login(@Valid @RequestBody Login in, HttpServletRequest req) {
        var u = password(in, req);
        boolean second = u.str("totpSecret") != null && !factors.trusted(u, in.device());
        if (second) {
            if (in.code() == null || in.code().isBlank()) {
                guard.known(req.getRemoteAddr());
                throw new ApiException(401, "code_required", "Shkruani kodin nga telefoni.");
            }
            if (!factors.any(u.id("id"), in.code(), in.ticket())) throw new ApiException(401, "bad_code", "Kodi është i gabuar ose ka skaduar.");
        }
        guard.success(req.getRemoteAddr(), in.username().trim());
        if (!u.bool("active")) throw ApiException.forbidden("Kjo llogari është çaktivizuar.");
        if ("suspended".equals(u.str("status"))) throw ApiException.forbidden("Llogaria e marketit është çaktivizuar. Kontaktoni administratorin.");
        if (u.time("tempUntil") != null && u.time("tempUntil").isBefore(Instant.now())) throw ApiException.forbidden("Fjalëkalimi i përkohshëm ka skaduar. Kërkojini administratorit një të ri.");
        db.exec("update users set failed_logins = 0, locked_until = null, last_login_at = now() where id = :id", "id", u.id("id"));
        var out = new HashMap<String, Object>(Map.of("token", sessions.create(u.id("id"), u.id("businessId"), req.getHeader("User-Agent"))));
        if (u.id("businessId") != null) audit.log(u.id("businessId"), u.id("id"), u.str("fullName"), "staff.login", u.id("id"), "Hyri në program" + at(in.where()));
        if (second && Boolean.TRUE.equals(in.trust())) out.put("device", factors.trust(u));
        return out;
    }

    private static String at(String device) { return device == null || device.isBlank() ? "" : " te pajisja «" + device.trim() + "»"; }

    /** Ndërrimi i punëtorit me PIN bëhet në pajisje: këtu vetëm shënohet, edhe kur ka ndodhur pa internet. */
    @Access(kind = Kind.SIGNED_IN)
    @org.springframework.transaction.annotation.Transactional
    @PostMapping("/entered")
    public Map<String, Object> entered(@Valid @RequestBody Entered in) {
        return once.run(() -> {
            if (Ctx.user().businessId() != null) audit.log("staff.login", null, Ctx.user().id(), "Hyri me PIN" + at(in.where()));
            return Map.of("ok", true);
        });
    }

    /** Kod me email si hap i dytë i kyçjes: vetëm pasi fjalëkalimi është i saktë. */
    @Access(kind = Kind.PUBLIC)
    @PostMapping("/login/email")
    public Map<String, Object> loginEmail(@Valid @RequestBody Login in, HttpServletRequest req) {
        var u = password(in, req);
        if (u.str("totpSecret") == null) throw ApiException.bad("Për këtë llogari nuk kërkohet kod.");
        guard.known(req.getRemoteAddr());
        return Map.of("ticket", factors.sendCode(u));
    }

    /** Kod me email për një veprim të ndjeshëm te Siguria. */
    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/code")
    public Map<String, Object> code() { return Map.of("ticket", factors.sendCode(self())); }

    private Db.Row self() { return db.one("select * from users where id = :id", "id", Ctx.user().id()); }

    private void note(String action, String text) {
        CurrentUser u = Ctx.user();
        if (u.businessId() != null) audit.log(u.businessId(), u.id(), u.name(), action, u.id(), text);
    }

    private void tell(String to, String subject, String text) { mail.later(to, subject, "Llogaria «" + Ctx.user().username() + "»: " + text + "\n\nNëse nuk e bëtë ju, ndryshojeni menjëherë fjalëkalimin dhe telefononi administratorin."); }

    /** Fjalëkalimi dhe, me dy hapat e ndezur, edhe një kod. */
    private Db.Row sure(String password, String code, String ticket, HttpServletRequest req) {
        reauth.check(password, req);
        var u = self();
        factors.require(u, code, ticket);
        guard.success(req.getRemoteAddr(), "" + u.id("id"));
        return u;
    }

    /** Me dy hapat e ndezur, kjo nis kalimin te një telefon i ri; i vjetri vlen derisa i riu të konfirmohet. */
    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/two-step/start")
    public Map<String, Object> startTwoStep(@Valid @RequestBody Secret in, HttpServletRequest req) {
        var u = sure(in.password(), in.code(), in.ticket(), req);
        String secret = Totp.secret();
        db.exec("update users set totp_pending = :s where id = :id", "s", secret, "id", u.id("id"));
        return Map.of("secret", secret, "uri", "otpauth://totp/MarketetOS:" + Ctx.user().username().replace("@", "%40") + "?secret=" + secret + "&issuer=MarketetOS");
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/two-step/confirm")
    public Map<String, Object> confirmTwoStep(@Valid @RequestBody Confirm in, HttpServletRequest req) {
        UUID id = Ctx.user().id();
        if (guard.attempt(req.getRemoteAddr(), "" + id)) throw LoginGuard.locked();
        var u = self();
        String secret = u.str("totpPending");
        if (secret == null) throw ApiException.bad("Filloni nga e para.");
        var step = Totp.match(secret, in.code().replaceAll("\\s", ""));
        if (step.isEmpty()) throw ApiException.bad("Kodi nuk përputhet. Kontrolloni që ora e telefonit të jetë automatike.");
        guard.success(req.getRemoteAddr(), "" + id);
        db.exec("update users set totp_secret = :s, totp_pending = null, totp_step = :t where id = :id", "s", secret, "t", step.getAsLong(), "id", id);
        var spare = factors.newSpare(id);
        sessions.deleteOthers(id, SessionService.token(req).orElse(null));
        boolean moved = u.str("totpSecret") != null;
        note("staff.two_step", moved ? "Ndërroi telefonin e kyçjes me dy hapa" : "Ndezi kyçjen me dy hapa");
        tell(u.str("email"), moved ? "Telefoni i kodeve u ndërrua" : "Kyçja me dy hapa u ndez", moved ? "kodet jepen tani nga një telefon tjetër." : "në kyçje kërkohet tani edhe një kod.");
        return Map.of("codes", spare);
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/two-step/codes")
    public Map<String, Object> spareCodes(@Valid @RequestBody Secret in, HttpServletRequest req) {
        var u = sure(in.password(), in.code(), in.ticket(), req);
        if (u.str("totpSecret") == null) throw ApiException.bad("Ndizni së pari kyçjen me dy hapa.");
        note("staff.two_step", "Mori kode të reja rezervë");
        tell(u.str("email"), "Kode të reja rezervë", "u krijuan kode të reja rezervë; të vjetrat nuk vlejnë më.");
        return Map.of("codes", factors.newSpare(u.id("id")));
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/two-step/off")
    public Map<String, Object> stopTwoStep(@Valid @RequestBody Secret in, HttpServletRequest req) {
        if (Ctx.user().superAdmin() || self().bool("twoStepRequired")) throw ApiException.forbidden("Për këtë llogari kyçja me dy hapa është e detyrueshme. Mund ta ndërroni vetëm telefonin.");
        var u = sure(in.password(), in.code(), in.ticket(), req);
        db.exec("update users set totp_secret = null, totp_pending = null, totp_codes = '{}' where id = :id", "id", u.id("id"));
        note("staff.two_step", "Fiku kyçjen me dy hapa");
        tell(u.str("email"), "Kyçja me dy hapa u fik", "në kyçje kërkohet tani vetëm fjalëkalimi.");
        return Map.of("ok", true);
    }

    /** Hapi i parë: kodi shkon te adresa e re, që ruhet vetëm pasi të konfirmohet. */
    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/email")
    public Map<String, Object> email(@Valid @RequestBody Email in, HttpServletRequest req) {
        if (!Ctx.user().superAdmin() && !Ctx.user().owner()) throw ApiException.forbidden("Fjalëkalimin tuaj e rivendos pronari, prandaj email-i nuk duhet.");
        if (!mail.ready()) throw ApiException.conflict("Ky server nuk është lidhur ende me një shërbim email-i.");
        var u = sure(in.password(), in.code(), in.ticket(), req);
        guard.limit("email|" + u.id("id"), 8, 3_600_000);
        String t = factors.ticket(u.id("id"), "email", in.email());
        factors.send(t, in.email(), "Ky kod e lidh këtë email me llogarinë «" + u.str("username") + "».", false);
        return Map.of("ticket", t);
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/email/confirm")
    public Map<String, Object> confirmEmail(@Valid @RequestBody EmailCode in) {
        UUID id = Ctx.user().id();
        var t = factors.attempt(in.ticket(), "email").filter(x -> id.equals(x.id("userId")));
        if (t.isEmpty() || !factors.takeCode(in.ticket(), in.code())) throw new ApiException(400, "bad_code", "Kodi është i gabuar ose ka skaduar.");
        String old = self().str("email"), now = t.get().str("email");
        db.exec("update users set email = :e where id = :id", "e", now, "id", id);
        note("staff.email", old == null ? "Verifikoi email-in" : "Ndërroi email-in");
        if (old != null && !old.equalsIgnoreCase(now)) tell(old, "Email-i i llogarisë u ndërrua", "kodet dërgohen tani te një adresë tjetër.");
        return Map.of("ok", true);
    }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/logout")
    public Map<String, Object> logout(HttpServletRequest req) {
        sessions.authenticate(req).filter(u -> u.businessId() != null).ifPresent(u -> audit.log(u.businessId(), u.id(), u.name(), "staff.logout", u.id(), "Doli nga programi"));
        SessionService.token(req).ifPresent(sessions::delete);
        return Map.of("ok", true);
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/password")
    public Map<String, Object> password(@Valid @RequestBody ChangePassword in, HttpServletRequest req) {
        UUID id = Ctx.user().id();
        reauth.check(in.current(), req);
        guard.success(req.getRemoteAddr(), "" + id);
        if (in.current().equals(in.next())) throw ApiException.bad("Zgjidhni një fjalëkalim të ri, të ndryshëm nga i vjetri.");
        db.exec("update users set password_hash = :h, must_change_password = false, temp_until = null where id = :id", "h", passwords.hash(in.next(), Ctx.user().username()), "id", id);
        sessions.deleteOthers(id, SessionService.token(req).orElse(null));
        tell(self().str("email"), "Fjalëkalimi juaj u ndryshua", "fjalëkalimi u ndryshua.");
        return Map.of("ok", true);
    }

    @Access(kind = Kind.SIGNED_IN)
    @GetMapping("/me")
    public Map<String, Object> me() {
        CurrentUser u = Ctx.user();
        var out = new LinkedHashMap<String, Object>();
        out.put("id", u.id());
        out.put("name", u.name());
        out.put("username", u.username());
        out.put("kind", u.kind());
        out.put("permissions", u.permissions());
        out.put("staffNo", db.one("select staff_no from users where id = :id", "id", u.id()).get("staffNo"));
        out.put("mustChangePassword", u.mustChangePassword());
        out.put("subscriptionExpired", u.subscriptionExpired());
        var own = self();
        out.put("twoStep", own.str("totpSecret") != null);
        out.put("twoStepDue", u.twoStepDue());
        out.put("twoStepRequired", u.superAdmin() || own.bool("twoStepRequired"));
        out.put("spareLeft", own.strings("totpCodes").size());
        out.put("email", own.str("email"));
        out.put("mailReady", mail.ready());
        if (u.businessId() != null) {
            out.put("utcOffset", java.time.ZoneId.of(u.timezone()).getRules().getOffset(Instant.now()).getTotalSeconds());
            var b = db.one("""
                    select id, name, tax_number, address, phone, currency, timezone, vat_registered, default_vat, receipt_footer, expiry_alert_days, stock_policy, paid_until, plan, fiscal_mode, fiscal_no, fiscal_app_id, legal_name, vat_number, bank_name, bank_account, vat_exempt_note, md5(logo) as logo_hash
                    from businesses where id = :id""", "id", u.businessId());
            if (props.fiscalAppId() != null) b.put("fiscalAppId", props.fiscalAppId());
            b.put("fiscalDeveloper", props.fiscalDeveloper());
            b.put("fiscalCertified", props.fiscalAppId() != null);
            out.put("business", b);
            out.put("stores", db.list("select id, name, address, phone, city, fiscal_branch from stores where id = any(:ids) order by created_at",
                    "ids", u.stores().toArray(UUID[]::new)));
        }
        return out;
    }
}
