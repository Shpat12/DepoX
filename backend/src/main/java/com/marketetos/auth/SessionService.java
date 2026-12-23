package com.marketetos.auth;

import com.marketetos.core.*;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.*;
import java.util.*;

/** Sesione të ruajtura në server: çaktivizimi i një llogarie vlen menjëherë, pa pritur skadimin e ndonjë token-i. */
@Service
public class SessionService {
    public static final Duration TTL = Duration.ofDays(30);
    /** Ditë tolerancë pas skadimit të abonimit para se marketi të kalojë në vetëm-lexim. */
    private static final int GRACE_DAYS = 7;

    private final Db db;
    private final SecureRandom random = new SecureRandom();

    public SessionService(Db db) { this.db = db; }

    public String create(UUID userId, UUID businessId, String userAgent) {
        byte[] b = new byte[32];
        random.nextBytes(b);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(b);
        db.exec("insert into sessions (token_hash, user_id, business_id, user_agent, expires_at) values (:h, :u, :b, :a, :e)",
                "h", hash(token), "u", userId, "b", businessId,
                "a", userAgent == null ? null : userAgent.substring(0, Math.min(200, userAgent.length())), "e", Instant.now().plus(TTL));
        return token;
    }

    /** Aplikacioni e dërgon token-in vetë në header; pa cookie, faqet e internetit nuk mund ta shfrytëzojnë sesionin. */
    public static Optional<String> token(HttpServletRequest req) {
        String h = req.getHeader("Authorization");
        return h != null && h.startsWith("Bearer ") ? Optional.of(h.substring(7).trim()).filter(t -> !t.isEmpty()) : Optional.empty();
    }

    public Optional<CurrentUser> authenticate(HttpServletRequest req) {
        return token(req).flatMap(t -> {
            String h = hash(t);
            var row = db.find("""
                    select u.*, s.last_seen, b.status as business_status, b.timezone, b.paid_until
                    from sessions s join users u on u.id = s.user_id left join businesses b on b.id = u.business_id
                    where s.token_hash = :h and s.expires_at > now() and u.active""", "h", h);
            if (row.isEmpty()) return Optional.empty();
            var u = row.get();
            if ("suspended".equals(u.str("businessStatus"))) return Optional.empty();
            if (u.time("lastSeen").isBefore(Instant.now().minus(Duration.ofHours(1))))
                db.exec("update sessions set last_seen = now(), expires_at = :e where token_hash = :h", "h", h, "e", Instant.now().plus(TTL));
            return Optional.of(load(u));
        });
    }

    private CurrentUser load(Db.Row u) {
        UUID id = u.id("id"), business = u.id("businessId");
        boolean owner = u.str("kind").equals("owner");
        Set<String> perms = new TreeSet<>();
        Set<UUID> stores = new LinkedHashSet<>();
        if (owner) perms.addAll(Perm.ALL);
        if (business != null) {
            if (!owner) {
                db.list("select r.permissions from user_roles ur join roles r on r.id = ur.role_id where ur.user_id = :u", "u", id)
                        .forEach(r -> perms.addAll(r.strings("permissions")));
                perms.addAll(u.strings("granted"));
                u.strings("denied").forEach(perms::remove);
                perms.retainAll(Perm.ALL);
            }
            db.list("""
                    select s.id from stores s where s.business_id = :b and s.active
                      and (:all or exists (select from user_stores us where us.user_id = :u and us.store_id = s.id))
                    order by s.created_at""", "b", business, "all", owner || u.bool("allStores"), "u", id)
                    .forEach(r -> stores.add(r.id("id")));
        }
        LocalDate paid = (LocalDate) u.get("paidUntil");
        String tz = business == null ? "UTC" : u.str("timezone");
        boolean expired = paid != null && LocalDate.now(ZoneId.of(tz)).isAfter(paid.plusDays(GRACE_DAYS));
        return new CurrentUser(id, business, u.str("kind"), u.str("fullName"), u.str("username"), perms, stores, tz,
                u.bool("mustChangePassword"), u.str("totpSecret") == null && (business == null || u.bool("twoStepRequired")), expired);
    }

    public void delete(String token) { db.exec("delete from sessions where token_hash = :h", "h", hash(token)); }

    public void deleteOthers(UUID userId, String keepToken) {
        db.exec("delete from sessions where user_id = :u and token_hash <> :h", "u", userId, "h", keepToken == null ? "" : hash(keepToken));
    }

    @Scheduled(cron = "0 17 4 * * *")
    void cleanup() { db.exec("delete from sessions where expires_at < now()"); }

    static String hash(String token) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
