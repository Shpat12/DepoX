package com.marketetos.auth;

import com.marketetos.core.*;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.security.*;
import java.util.*;

/**
 * Tri mënyrat që e vërtetojnë përdoruesin përveç fjalëkalimit: kodi i aplikacionit («app»), kodi rezervë («spare») dhe kodi me email («email»).
 * Çdo kod vlen një herë.
 */
@Component
class Factors {
    static final Set<String> WAYS = Set.of("app", "spare", "email");
    private static final int TRIES = 6, HOUR = 3_600_000;
    private static final SecureRandom RANDOM = new SecureRandom();

    private final Db db;
    private final MailService mail;
    private final LoginGuard guard;

    Factors(Db db, MailService mail, LoginGuard guard) {
        this.db = db;
        this.mail = mail;
        this.guard = guard;
    }

    static String random() {
        byte[] b = new byte[32];
        RANDOM.nextBytes(b);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(b);
    }

    /** Ndryshon sapo ndryshon fjalëkalimi ose telefoni. */
    static String mark(Db.Row u) { return SessionService.hash(u.str("passwordHash") + "|" + u.str("totpSecret")); }

    /* ── Kodi i aplikacionit dhe kodi rezervë ── */

    boolean app(UUID user, String code) {
        String secret = db.one("select totp_secret from users where id = :id", "id", user).str("totpSecret"), c = clean(code);
        if (secret == null || !c.matches("\\d{6}")) return false;
        var step = Totp.match(secret, c);
        return step.isPresent() && db.exec("update users set totp_step = :s where id = :id and totp_step < :s", "s", step.getAsLong(), "id", user) == 1;
    }

    boolean spare(UUID user, String code) {
        return db.exec("update users set totp_codes = array_remove(totp_codes, :h) where id = :id and totp_secret is not null and :h = any(totp_codes)", "h", SessionService.hash(user + clean(code)), "id", user) == 1;
    }

    /** Cilido nga tri kodet, pa e pyetur përdoruesin se cili është. Bileta ekziston vetëm nëse u kërkua kod me email. */
    boolean any(UUID user, String code, String ticket) {
        if (code == null || code.isBlank()) return false;
        if (!clean(code).matches("\\d{6}")) return spare(user, code);
        return ticket != null && email(ticket, "code", user, code) || app(user, code);
    }

    /** Me dy hapat e ndezur, veprimet e ndjeshme duan edhe një kod, jo vetëm fjalëkalimin. */
    void require(Db.Row u, String code, String ticket) {
        if (u.str("totpSecret") == null) return;
        if (code == null || code.isBlank()) throw new ApiException(400, "code_required", "Shkruani edhe kodin nga telefoni, një kod rezervë ose kodin nga email-i.");
        if (!any(u.id("id"), code, ticket)) throw new ApiException(400, "bad_code", "Kodi është i gabuar ose ka skaduar.");
    }

    static String clean(String code) { return code.replaceAll("[\\s-]", "").toUpperCase(); }

    List<String> newSpare(UUID user) {
        var spare = Totp.spare();
        db.exec("update users set totp_codes = :c where id = :id", "c", spare.stream().map(c -> SessionService.hash(user + clean(c))).toArray(String[]::new), "id", user);
        return spare;
    }

    /* ── Kodi me email ── */

    String ticket(UUID user, String purpose, String email) {
        String t = random();
        db.exec("insert into auth_tickets (hash, user_id, purpose, email, expires_at) values (:h, :u, :p, :e, now() + interval '15 minutes')", "h", SessionService.hash(t), "u", user, "p", purpose, "e", email);
        return t;
    }

    /** Kodi vlen 10 minuta. Dërgimi i dytë e zëvendëson të parin. [quiet]: pa treguar nëse u dërgua. */
    void send(String ticket, String email, String why, boolean quiet) {
        String code = "%06d".formatted(RANDOM.nextInt(1_000_000)), h = SessionService.hash(ticket);
        db.exec("update auth_tickets set code_hash = :c, sent_at = now() where hash = :h", "c", SessionService.hash(ticket + code), "h", h);
        String text = "Kodi juaj është: " + code + "\n\n" + why + "\nKodi vlen 10 minuta dhe vetëm një herë. Mos ia jepni askujt, as administratorit.\n\nNëse nuk e kërkuat ju, mos bëni asgjë: pa këtë kod askush nuk vazhdon.";
        if (quiet) mail.later(email, "Kodi juaj MarketetOS", text);
        else mail.send(email, "Kodi juaj MarketetOS", text);
    }

    /** Kod për hapin e dytë të kyçjes ose për një veprim të ndjeshëm. */
    String sendCode(Db.Row u) {
        if (u.str("email") == null) throw ApiException.bad("Kjo llogari nuk ka email të verifikuar. Përdorni aplikacionin ose një kod rezervë.");
        if (!mail.ready()) throw ApiException.conflict("Ky server nuk është lidhur ende me një shërbim email-i.");
        guard.limit("email|" + u.id("id"), 8, HOUR);
        String t = ticket(u.id("id"), "code", null);
        send(t, u.str("email"), "Dikush me fjalëkalimin tuaj po hyn ose po ndryshon sigurinë e llogarisë «" + u.str("username") + "».", false);
        return t;
    }

    /** Tentimi numërohet para krahasimit, që tentimet paralele të mos e anashkalojnë kufirin. */
    Optional<Db.Row> attempt(String ticket, String purpose) {
        return db.find("update auth_tickets set tries = tries + 1 where hash = :h and purpose = :p and expires_at > now() and tries < :n returning *", "h", SessionService.hash(ticket), "p", purpose, "n", TRIES);
    }

    boolean email(String ticket, String purpose, UUID user, String code) {
        return attempt(ticket, purpose).filter(t -> user.equals(t.id("userId"))).isPresent() && takeCode(ticket, code);
    }

    boolean takeCode(String ticket, String code) {
        return db.exec("update auth_tickets set code_hash = null where hash = :h and code_hash = :c and sent_at > now() - interval '10 minutes'",
                "h", SessionService.hash(ticket), "c", SessionService.hash(ticket + clean(code))) == 1;
    }

    /* ── Pajisjet e besuara ── */

    String trust(Db.Row u) {
        String t = random();
        db.exec("insert into trusted_devices (hash, user_id, mark, expires_at) values (:h, :u, :m, now() + interval '30 days')", "h", SessionService.hash(t), "u", u.id("id"), "m", mark(u));
        return t;
    }

    boolean trusted(Db.Row u, String device) {
        return device != null && db.find("select 1 as x from trusted_devices where hash = :h and user_id = :u and mark = :m and expires_at > now()", "h", SessionService.hash(device), "u", u.id("id"), "m", mark(u)).isPresent();
    }

    @Scheduled(cron = "0 11 4 * * *")
    void cleanup() {
        db.exec("delete from auth_tickets where expires_at < now()");
        db.exec("delete from trusted_devices where expires_at < now()");
    }
}
