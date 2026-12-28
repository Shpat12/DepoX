package com.marketetos.fiscal;

import com.marketetos.core.*;
import org.slf4j.*;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.io.IOException;
import java.time.*;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Dërgon kuponët te ATK-ja. Arka e kërkon dërgimin menjëherë pas shitjes dhe pret përgjigjen para se të printojë ({@link #now}).
 * Çka mbeti pa u dërguar shkon vetë, sipas radhës së numrave, sapo ATK-ja të përgjigjet.
 */
@Component
public class FiscalSender {
    private static final Logger log = LoggerFactory.getLogger(FiscalSender.class);
    /** Pas kaq përgjigjeve 5xx me gabim të shkruar, kuponi quhet i refuzuar dhe pret njeriun. */
    private static final int GIVE_UP = 8;
    /** Sa pret klienti te arka, dhe sa pret puna në prapavijë. */
    private static final Duration AT_TILL = Duration.ofSeconds(5), LATER = Duration.ofSeconds(15);
    private static final String FREE = " and status = 'pending' and (claimed_at is null or claimed_at < now() - interval '40 seconds')";

    private final Db db;
    private final Atk atk;
    private final TransactionTemplate tx;
    /** Kur ATK-ja nuk u arrit, arkat nuk e presin: provon vetëm puna në prapavijë, gjithnjë e më rrallë. */
    private final Map<String, Instant> quiet = new ConcurrentHashMap<>();
    private final Map<String, Integer> misses = new ConcurrentHashMap<>();

    public FiscalSender(Db db, Atk atk, PlatformTransactionManager tm) {
        this.db = db;
        this.atk = atk;
        this.tx = new TransactionTemplate(tm);
    }

    /** Njeriu kërkoi të provohet tani: nuk pritet më. */
    public void wake(String mode) { quiet.remove(mode); }

    public boolean down(String mode) { return misses.getOrDefault(mode, 0) > 0; }

    /** Kuponi i sapo krijuar i lihet arkës disa sekonda: ajo e kërkon vetë dërgimin. */
    @Scheduled(fixedDelay = 5_000, initialDelay = 15_000)
    public void send() {
        for (String mode : List.of("live", "test")) {
            while (quiet.getOrDefault(mode, Instant.MIN).isBefore(Instant.now())) {
                var due = db.list("select id, business_id, mode, details, signature, attempts from fiscal_coupons c where mode = :m and next_try <= now() and created_at < now() - interval '10 seconds'" + FREE
                        + " and not exists (select from fiscal_coupons o where o.business_id = c.business_id and o.mode = c.mode and o.coupon_no = c.reference_no and o.status = 'pending')"
                        // Anulimi ose kthimi nga një arkë tjetër pret kuponin e shitjes: ATK-ja nuk njeh një numër që s'e ka marrë.
                        + " order by register_id, coupon_no limit 100", "m", mode);
                boolean reached = true;
                for (var c : due) if (claim(c.id("id")) && !(reached = one(c, LATER))) break;
                if (!reached || due.size() < 100) break;
            }
        }
    }

    /** Dërgon një kupon tani dhe kthen çka tha ATK-ja: sent, pending (printohet «OFFLINE») ose failed. */
    public Map<String, Object> now(UUID id) {
        var c = Objects.requireNonNull(tx.execute(t -> {
            var r = db.one("select id, business_id, store_id, register_id, coupon_no, reference_no, mode, status, details, signature, attempts from fiscal_coupons where id = :id", "id", id);
            Ctx.store(r.id("storeId"));
            return r;
        }));
        if (c.str("status").equals("pending") && !quiet.getOrDefault(c.str("mode"), Instant.MIN).isAfter(Instant.now()) && first(c) && Boolean.TRUE.equals(tx.execute(t -> claim(id)))) one(c, AT_TILL);
        return Objects.requireNonNull(tx.execute(t -> {
            // Pa përgjigje: klienti merr kuponin «OFFLINE». I refuzuari nuk printohet.
            db.exec("update fiscal_coupons set offline = offline or status = 'pending', printed = printed and status <> 'failed' where id = :id", "id", id);
            var r = db.one("select status, error, transaction_no, offline from fiscal_coupons where id = :id", "id", id);
            var out = new LinkedHashMap<String, Object>(r);
            out.putAll(waiting(new UUID[]{c.id("storeId")}, c.str("mode")));
            return out;
        }));
    }

    Map<String, Object> waiting(UUID[] stores, String mode) {
        var r = db.one("select count(*) filter (where status = 'pending') as waiting, count(*) filter (where status = 'failed') as refused from fiscal_coupons where status in ('pending','failed') and store_id = any(:s) and mode = :m", "s", stores, "m", mode);
        r.put("down", down(mode));
        return r;
    }

    /** Radha e numrave: para këtij kuponi nuk duhet të presë asnjë tjetër i së njëjtës arkë, as kuponi i shitjes që po anulohet a kthehet. Pritet vetëm ai që po dërgohet pikërisht tani. */
    private boolean first(Db.Row c) {
        for (int i = 0; i < 12; i++) {
            var older = Objects.requireNonNull(tx.execute(t -> db.one("select count(*) as n, count(*) filter (where claimed_at > now() - interval '10 seconds') as busy from fiscal_coupons where status = 'pending' and mode = :m and business_id = :b and (attempts = 0 and register_id = :r and coupon_no < :n or coupon_no = :o)",
                    "m", c.str("mode"), "b", c.id("businessId"), "r", c.id("registerId"), "n", c.get("couponNo"), "o", c.get("referenceNo"))));
            if (older.lng("n") == 0) return true;
            if (older.lng("busy") == 0) return false;
            try {
                Thread.sleep(250);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return false;
            }
        }
        return false;
    }

    private boolean claim(UUID id) { return db.exec("update fiscal_coupons set claimed_at = now() where id = :id" + FREE, "id", id) > 0; }

    /** Kthen false kur ATK-ja nuk u arrit: të tjerët nuk provohen tani. */
    private boolean one(Db.Row c, Duration limit) {
        int tries = (int) c.lng("attempts") + 1;
        String mode = c.str("mode");
        try {
            var r = atk.post(mode, "/pos/coupon", Map.of("details", c.str("details"), "signature", c.str("signature")), limit);
            if (r.ok()) {
                String no = r.text("transaction_id");
                tx.executeWithoutResult(t -> {
                    db.exec("update fiscal_coupons set status = 'sent', transaction_no = :t, error = null, attempts = :n, sent_at = now(), claimed_at = null where id = :id", "t", no, "n", tries, "id", c.id("id"));
                    note(c, "sent", no);
                });
                reached(mode);
                return true;
            }
            String error = r.text("error");
            if (error == null) return missed(c, "ATK-ja nuk u arrit (përgjigja " + r.status() + ").");
            boolean refused = r.status() / 100 == 4 && r.status() != 408 && r.status() != 429 || tries >= GIVE_UP;
            String text = "ATK " + r.status() + ": " + error.substring(0, Math.min(300, error.length()));
            tx.executeWithoutResult(t -> {
                db.exec("update fiscal_coupons set status = :s, error = :e, attempts = :n, next_try = :t, claimed_at = null where id = :id", "s", refused ? "failed" : "pending", "e", text, "n", tries,
                        "t", Instant.now().plusSeconds(Math.min(1800, 15L << Math.min(tries, 8))), "id", c.id("id"));
                note(c, refused ? "refused" : "error", text);
            });
            reached(mode);
            return true;
        } catch (IOException e) {
            return missed(c, "ATK-ja nuk u arrit.");
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    private boolean missed(Db.Row c, String text) {
        String mode = c.str("mode");
        tx.executeWithoutResult(t -> db.exec("update fiscal_coupons set error = :e, claimed_at = null where id = :id", "e", text, "id", c.id("id")));
        int n = misses.merge(mode, 1, Integer::sum);
        quiet.put(mode, Instant.now().plusSeconds(Math.min(60, 5L << Math.min(n, 4))));
        if (n == 1) {
            log.warn("ATK ({}) nuk u arrit", mode);
            event(mode, "offline", text);
        }
        return false;
    }

    private void reached(String mode) {
        quiet.remove(mode);
        if (misses.remove(mode) != null) event(mode, "online", "Lidhja me ATK-në u kthye.");
    }

    private void note(Db.Row c, String kind, String detail) {
        db.exec("insert into fiscal_log (business_id, coupon_id, mode, kind, detail) values (:b, :c, :m, :k, :d)", "b", c.id("businessId"), "c", c.id("id"), "m", c.str("mode"), "k", kind, "d", detail);
    }

    /** Ndërprerja u takon të gjitha marketeve: shënohet jashtë marketit të arkës që e vuri re. */
    private void event(String mode, String kind, String detail) {
        Thread.ofVirtual().start(() -> {
            try {
                db.exec("insert into fiscal_log (business_id, mode, kind, detail) select id, :m, :k, :d from businesses where fiscal_mode = :m", "m", mode, "k", kind, "d", detail);
            } catch (RuntimeException e) {
                log.warn("Ngjarja «{}» nuk u shënua: {}", kind, e.toString());
            }
        });
    }
}
