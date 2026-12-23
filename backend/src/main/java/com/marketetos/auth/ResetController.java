package com.marketetos.auth;

import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/**
 * «Kam harruar fjalëkalimin», për pronarin dhe Super Adminin. Me dy hapat e ndezur duhen dy mënyra të ndryshme:
 * kush ka vetëm email-in ose vetëm telefonin, nuk e merr llogarinë. Asnjë përgjigje nuk tregon nëse llogaria ekziston.
 */
@RestController
@RequestMapping("/api/auth/reset")
public class ResetController {
    private static final int HOUR = 3_600_000;
    private final Db db;
    private final Factors factors;
    private final MailService mail;
    private final Passwords passwords;
    private final SessionService sessions;
    private final LoginGuard guard;

    ResetController(Db db, Factors factors, MailService mail, Passwords passwords, SessionService sessions, LoginGuard guard) {
        this.db = db;
        this.factors = factors;
        this.mail = mail;
        this.passwords = passwords;
        this.sessions = sessions;
        this.guard = guard;
    }

    public record Start(@NotBlank @Size(max = 60) String username) {}
    public record Ticket(@NotBlank @Size(max = 80) String ticket) {}
    public record Prove(@NotBlank @Size(max = 80) String ticket, @NotNull @Pattern(regexp = "app|spare|email") String way, @NotBlank @Size(max = 20) String code) {}
    public record Finish(@NotBlank @Size(max = 80) String ticket, @NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String password) {}

    private static ApiException over() { return new ApiException(400, "reset_over", "Kërkesa ka skaduar ose pati shumë tentime. Filloni nga e para."); }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/start")
    public Map<String, Object> start(@Valid @RequestBody Start in, HttpServletRequest req) {
        String name = in.username().trim().toLowerCase(), from = LoginGuard.network(req.getRemoteAddr());
        guard.limit("reset|" + from, 20, HOUR);
        guard.limit("reset|" + from + "|" + name, 6, HOUR);
        guard.limit("reset|*|" + name, 30, HOUR);
        // Super Admin-i pa telefon të lidhur e kthen llogarinë vetëm me komandën te serveri: vetëm email-i nuk mjafton për të.
        var u = db.find("""
                select u.id from users u left join businesses b on b.id = u.business_id
                where lower(u.username) = :n and u.active and (u.kind = 'owner' and b.status = 'active' or u.kind = 'super_admin' and u.totp_secret is not null)""", "n", name);
        return Map.of("ticket", factors.ticket(u.map(x -> x.id("id")).orElse(null), "reset", null), "mail", mail.ready());
    }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/email")
    public Map<String, Object> email(@Valid @RequestBody Ticket in) {
        if (!mail.ready()) throw ApiException.conflict("Ky server nuk dërgon email. Përdorni aplikacionin dhe një kod rezervë, ose kërkojani administratorit.");
        var t = db.find("select user_id from auth_tickets where hash = :h and purpose = 'reset' and expires_at > now()", "h", SessionService.hash(in.ticket())).orElseThrow(ResetController::over);
        guard.limit("resetmail|" + in.ticket(), 3, HOUR);
        if (t.id("userId") != null) {
            var u = db.one("select username, email from users where id = :id", "id", t.id("userId"));
            if (u.str("email") != null) {
                guard.limit("resetmail|" + t.id("userId"), 40, HOUR);
                factors.send(in.ticket(), u.str("email"), "Dikush po vendos fjalëkalim të ri për llogarinë «" + u.str("username") + "».", true);
            }
        }
        return Map.of("ok", true);
    }

    /** done = mund të vendoset fjalëkalimi; përndryshe duhet edhe një mënyrë tjetër. */
    @Access(kind = Kind.PUBLIC)
    @PostMapping("/prove")
    public Map<String, Object> prove(@Valid @RequestBody Prove in) {
        var t = factors.attempt(in.ticket(), "reset").orElseThrow(ResetController::over);
        UUID user = t.id("userId");
        var proved = new TreeSet<>(t.strings("proved"));
        if (proved.contains(in.way())) throw ApiException.bad("Kjo mënyrë u përdor. Tani duhet një mënyrë tjetër.");
        boolean ok = user != null && switch (in.way()) {
            case "email" -> factors.takeCode(in.ticket(), in.code());
            case "app" -> factors.app(user, in.code());
            default -> factors.spare(user, in.code());
        };
        if (!ok) throw new ApiException(400, "bad_code", "Kodi është i gabuar ose ka skaduar.");
        db.exec("update auth_tickets set proved = array_append(proved, :w), tries = 0 where hash = :h and not :w = any(proved)", "w", in.way(), "h", SessionService.hash(in.ticket()));
        proved.add(in.way());
        return Map.of("done", enough(user, proved), "proved", proved);
    }

    private boolean enough(UUID user, Set<String> proved) {
        return proved.size() >= (db.one("select totp_secret is not null as x from users where id = :id", "id", user).bool("x") ? 2 : 1);
    }

    @Access(kind = Kind.PUBLIC)
    @PostMapping("/finish")
    public Map<String, Object> finish(@Valid @RequestBody Finish in, HttpServletRequest req) {
        String h = SessionService.hash(in.ticket());
        var t = db.find("select user_id, proved from auth_tickets where hash = :h and purpose = 'reset' and expires_at > now()", "h", h).orElseThrow(ResetController::over);
        UUID user = t.id("userId");
        if (user == null || !enough(user, Set.copyOf(t.strings("proved")))) throw ApiException.forbidden("Duhet edhe një kod para se të vendosni fjalëkalimin.");
        var u = db.one("select username, business_id, full_name, email, active from users where id = :id", "id", user);
        String hash = passwords.hash(in.password(), u.str("username"));
        // Bileta vlen një herë, edhe për dy kërkesa njëherësh.
        if (!u.bool("active") || db.exec("delete from auth_tickets where hash = :h", "h", h) == 0) throw over();
        db.exec("update users set password_hash = :p, must_change_password = false, temp_until = null, failed_logins = 0, locked_until = null where id = :id", "p", hash, "id", user);
        db.exec("delete from sessions where user_id = :u", "u", user);
        db.exec("delete from auth_tickets where user_id = :u", "u", user);
        if (u.id("businessId") != null) db.exec("insert into audit_log (business_id, user_id, user_name, action, entity_id, summary) values (:b, :u, :n, 'staff.password', :u, 'Rivendosi fjalëkalimin e vet me kod')", "b", u.id("businessId"), "u", user, "n", u.str("fullName"));
        mail.later(u.str("email"), "Fjalëkalimi juaj u ndryshua", "Fjalëkalimi i llogarisë «" + u.str("username") + "» u rivendos dhe të gjitha pajisjet dolën nga llogaria.\n\nNëse nuk e bëtë ju, telefononi menjëherë administratorin.");
        return Map.of("token", sessions.create(user, u.id("businessId"), req.getHeader("User-Agent")));
    }
}
