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
    private final SessionService sessions;
    private final PasswordEncoder encoder;
    private final Passwords passwords;
    private final LoginGuard guard;
    private final String dummyHash;

    public AuthController(Db db, SessionService sessions, PasswordEncoder encoder, Passwords passwords, LoginGuard guard) {
        this.db = db;
        this.sessions = sessions;
        this.encoder = encoder;
        this.passwords = passwords;
        this.guard = guard;
        this.dummyHash = encoder.encode("x");
    }

    public record Login(@NotBlank @Size(max = 60) String username, @NotBlank @Size(max = 72) String password) {}
    public record ChangePassword(@NotBlank @Size(max = 72) String current, @NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String next) {}

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/login")
    public Map<String, Object> login(@Valid @RequestBody Login in, HttpServletRequest req) {
        String ip = req.getRemoteAddr(), name = in.username().trim();
        boolean blocked = guard.attempt(ip, name);
        var found = db.find("""
                select u.id, u.business_id, u.username, u.full_name, u.password_hash, u.active, u.locked_until, b.status
                from users u left join businesses b on b.id = u.business_id where lower(u.username) = lower(:n)""", "n", name);
        if (blocked) {
            found.filter(u -> u.id("businessId") != null).ifPresent(u -> db.exec("insert into audit_log (business_id, user_id, user_name, action, entity_id, summary) values (:b, :u, :n, 'staff.locked', :u, :t)",
                    "b", u.id("businessId"), "u", u.id("id"), "n", u.str("fullName"), "t", "Kyçja te llogaria «" + u.str("username") + "» u bllokua për 10 minuta pas shumë fjalëkalimeve të gabuara nga " + ip));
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
        guard.success(ip, name);
        var u = found.get();
        if (!u.bool("active")) throw ApiException.forbidden("Kjo llogari është çaktivizuar.");
        if ("suspended".equals(u.str("status"))) throw ApiException.forbidden("Llogaria e marketit është çaktivizuar. Kontaktoni administratorin.");
        db.exec("update users set failed_logins = 0, locked_until = null, last_login_at = now() where id = :id", "id", u.id("id"));
        String token = sessions.create(u.id("id"), u.id("businessId"), req.getHeader("User-Agent"));
        return Map.of("token", token);
    }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/logout")
    public Map<String, Object> logout(HttpServletRequest req) {
        SessionService.token(req).ifPresent(sessions::delete);
        return Map.of("ok", true);
    }

    @Access(kind = Kind.SIGNED_IN)
    @PostMapping("/password")
    public Map<String, Object> password(@Valid @RequestBody ChangePassword in, HttpServletRequest req) {
        UUID id = Ctx.user().id();
        // Një pajisje e lënë hapur nuk duhet të shërbejë për ta gjetur fjalëkalimin.
        if (guard.attempt(req.getRemoteAddr(), "" + id)) throw LoginGuard.locked();
        if (!encoder.matches(in.current(), db.one("select password_hash from users where id = :id", "id", id).str("passwordHash")))
            throw ApiException.bad("Fjalëkalimi aktual është i gabuar.");
        guard.success(req.getRemoteAddr(), "" + id);
        if (in.current().equals(in.next())) throw ApiException.bad("Zgjidhni një fjalëkalim të ri, të ndryshëm nga i vjetri.");
        db.exec("update users set password_hash = :h, must_change_password = false where id = :id", "h", passwords.hash(in.next(), Ctx.user().username()), "id", id);
        sessions.deleteOthers(id, SessionService.token(req).orElse(null));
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
        out.put("mustChangePassword", u.mustChangePassword());
        out.put("subscriptionExpired", u.subscriptionExpired());
        if (u.businessId() != null) {
            out.put("business", db.one("""
                    select id, name, tax_number, address, phone, currency, timezone, vat_registered, default_vat, receipt_footer, expiry_alert_days, paid_until, plan
                    from businesses where id = :id""", "id", u.businessId()));
            out.put("stores", db.list("select id, name, address, phone from stores where id = any(:ids) order by created_at",
                    "ids", u.stores().toArray(UUID[]::new)));
        }
        return out;
    }
}
