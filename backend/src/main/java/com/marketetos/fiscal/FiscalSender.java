package com.marketetos.fiscal;

import com.marketetos.core.*;
import org.slf4j.*;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.*;

import java.io.IOException;
import java.net.URI;
import java.net.http.*;
import java.time.*;
import java.util.*;

/** Dërgon kuponët te ATK-ja me radhë. Pa internet ose kur ATK-ja nuk punon, provon përsëri vetë, gjithnjë e më rrallë. */
@Component
public class FiscalSender {
    private static final Logger log = LoggerFactory.getLogger(FiscalSender.class);
    /** Pas kaq përgjigjeve 5xx me gabim të shkruar, kuponi quhet i refuzuar dhe pret njeriun. */
    private static final int GIVE_UP = 8;
    private final Db db;
    private final AppProps props;
    private final ObjectMapper json;
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).followRedirects(HttpClient.Redirect.NEVER).build();

    public FiscalSender(Db db, AppProps props, ObjectMapper json) {
        this.db = db;
        this.props = props;
        this.json = json;
    }

    @Scheduled(fixedDelay = 15_000, initialDelay = 15_000)
    public void send() {
        for (String mode : List.of("live", "test")) {
            for (var c : db.list("select id, details, signature, attempts from fiscal_coupons where status = 'pending' and mode = :m and next_try <= now() order by next_try, issued_at limit 100", "m", mode))
                if (!one(c, mode.equals("live") ? props.fiscalLiveUrl() : props.fiscalTestUrl())) break;
        }
    }

    /** Kthen false kur ATK-ja nuk u arrit: të tjerët nuk provohen tani. */
    private boolean one(Db.Row c, String base) {
        int tries = (int) c.lng("attempts") + 1;
        try {
            var q = HttpRequest.newBuilder(URI.create(base + "/pos/coupon")).timeout(Duration.ofSeconds(15)).header("Content-Type", "application/json")
                    .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(Map.of("details", c.str("details"), "signature", c.str("signature"))))).build();
            var r = http.send(q, HttpResponse.BodyHandlers.ofString());
            JsonNode body = null;
            try {
                body = json.readTree(r.body());
            } catch (JacksonException e) {
                // Përgjigje pa JSON, p.sh. faqe gabimi e një ndërmjetësi.
            }
            if (r.statusCode() / 100 == 2) {
                String no = body != null && body.has("transaction_id") ? body.get("transaction_id").asString() : null;
                db.exec("update fiscal_coupons set status = 'sent', transaction_no = :t, error = null, attempts = :n, sent_at = now() where id = :id", "t", no, "n", tries, "id", c.id("id"));
                return true;
            }
            String error = body != null && body.has("error") ? body.get("error").asString() : null;
            boolean refused = r.statusCode() / 100 == 4 && r.statusCode() != 408 && r.statusCode() != 429 || error != null && tries >= GIVE_UP;
            later(c, tries, refused, "ATK " + r.statusCode() + (error == null ? "" : ": " + error.substring(0, Math.min(300, error.length()))));
            return refused || error != null;
        } catch (IOException e) {
            log.warn("ATK nuk u arrit: {}", e.toString());
            later(c, tries, false, "ATK-ja nuk u arrit.");
            return false;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    private void later(Db.Row c, int tries, boolean refused, String error) {
        db.exec("update fiscal_coupons set status = :s, error = :e, attempts = :n, next_try = :t where id = :id", "s", refused ? "failed" : "pending", "e", error, "n", tries,
                "t", Instant.now().plusSeconds(Math.min(1800, 15L << Math.min(tries, 8))), "id", c.id("id"));
    }
}
