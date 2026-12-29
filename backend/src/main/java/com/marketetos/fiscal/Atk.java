package com.marketetos.fiscal;

import com.marketetos.core.*;
import org.springframework.stereotype.Component;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.*;

import java.io.IOException;
import java.net.URI;
import java.net.http.*;
import java.time.Duration;
import java.util.*;

/** Lidhja me shërbimin e fiskalizimit të ATK-së. */
@Component
class Atk {
    private static final org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger(Atk.class);
    private final AppProps props;
    private final ObjectMapper json;
    private final HttpClient http = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).connectTimeout(Duration.ofSeconds(4)).followRedirects(HttpClient.Redirect.NEVER).build();

    Atk(AppProps props, ObjectMapper json) {
        this.props = props;
        this.json = json;
    }

    record Answer(int status, JsonNode body) {
        /** Një faqe interneti me 200 (p.sh. hyrja e një Wi-Fi-je ose «mirëmbajtje») nuk është pranim nga ATK-ja. */
        boolean ok() { return status / 100 == 2 && body != null && body.isObject() && !body.hasNonNull("error"); }
        String text(String field) { return body == null || !body.isObject() || !body.hasNonNull(field) ? null : flat(body.get(field)); }

        /** ATK-ja e shkruan arsyen si tekst, listë ose objekt; mblidhen tekstet, që të lexohet nga njeriu. */
        private static String flat(JsonNode n) {
            if (n.isValueNode()) return n.asString();
            var parts = new ArrayList<String>();
            for (JsonNode x : n) if (!x.isNull()) parts.add(flat(x));
            String t = String.join(", ", parts);
            return t.isBlank() ? n.toString() : t;
        }

        /** Çka tha ATK-ja për refuzimin, sado e shkruar ndryshe. */
        String reason() {
            for (String k : List.of("error", "errors", "message", "detail")) if (text(k) instanceof String t && !t.isBlank()) return t.length() > 300 ? t.substring(0, 300) : t;
            return body != null && body.isString() && !body.asString().isBlank() ? body.asString() : "gabim " + status;
        }
    }

    Answer post(String mode, String path, Object body, Duration limit) throws IOException, InterruptedException {
        if (!mode.equals("live") && !mode.equals("test")) throw new IllegalStateException("Kjo gjendje nuk lidhet me ATK-në: " + mode);
        var q = HttpRequest.newBuilder(URI.create((mode.equals("live") ? props.fiscalLiveUrl() : props.fiscalTestUrl()) + path)).timeout(limit)
                .header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body))).build();
        // Afati i HttpRequest mbaron te kokat: një trup që ndalet në mes do ta mbante dërgimin përgjithmonë.
        var wait = http.sendAsync(q, HttpResponse.BodyHandlers.ofString());
        HttpResponse<String> r;
        try {
            r = wait.get(limit.toMillis(), java.util.concurrent.TimeUnit.MILLISECONDS);
        } catch (java.util.concurrent.TimeoutException e) {
            wait.cancel(true);
            throw new HttpTimeoutException("ATK-ja nuk e mbaroi përgjigjen");
        } catch (java.util.concurrent.ExecutionException e) {
            throw e.getCause() instanceof IOException io ? io : new IOException(e.getCause());
        }
        try {
            return new Answer(r.statusCode(), json.readTree(r.body()));
        } catch (JacksonException e) {
            return new Answer(r.statusCode(), null); // p.sh. faqe gabimi e një ndërmjetësi
        }
    }

    private Answer ask(String mode, String path, Map<String, ?> body) {
        try {
            var r = post(mode, path, body, Duration.ofSeconds(15));
            if (!r.ok()) {
                log.warn("ATK {} {}: përgjigja {}, {}", mode, path, r.status(), r.reason());
                throw ApiException.conflict("ATK-ja e refuzoi: " + r.reason());
            }
            return r;
        } catch (IOException e) {
            throw ApiException.conflict("ATK-ja nuk u arrit. Kontrolloni internetin e serverit dhe provoni përsëri.");
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw ApiException.conflict("Kërkesa u ndërpre.");
        }
    }

    private static long nui(Db.Row b) { return Long.parseLong(b.str("taxNumber").replaceAll("\\s", "")); }

    Map<String, String> verify(String mode, Db.Row b, long branch, long pos) {
        var r = ask(mode, "/ca/verify/" + nui(b), Map.of("fiscalization_no", b.str("fiscalNo"), "pos_id", pos, "branch_id", branch, "application_id", b.get("fiscalAppId")));
        if (!r.body().path("business_name").isString() || r.text("verification_code") == null) throw ApiException.conflict("Përgjigje e papritur nga ATK-ja.");
        return Map.of("businessName", r.text("business_name"), "verificationCode", r.text("verification_code"));
    }

    String certificate(String mode, Db.Row b, long branch, long pos, String name, String code, String csr) {
        var r = ask(mode, "/ca/signcsr", Map.of("business_name", name, "business_id", nui(b), "branch_id", branch, "verification_code", code, "pos_id", pos, "application_id", b.get("fiscalAppId"), "csr", csr));
        if (r.text("signed_certificate") == null) throw ApiException.conflict("Përgjigje e papritur nga ATK-ja.");
        return r.text("signed_certificate");
    }
}
