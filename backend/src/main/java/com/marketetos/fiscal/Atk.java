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
        String text(String field) { return body == null || !body.hasNonNull(field) ? null : body.get(field).asString(); }
    }

    Answer post(String mode, String path, Object body, Duration limit) throws IOException, InterruptedException {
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
            if (!r.ok()) throw ApiException.conflict("ATK-ja e refuzoi: " + Optional.ofNullable(r.text("error")).orElse("gabim " + r.status()));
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
        if (r.text("business_name") == null || r.text("verification_code") == null) throw ApiException.conflict("Përgjigje e papritur nga ATK-ja.");
        return Map.of("businessName", r.text("business_name"), "verificationCode", r.text("verification_code"));
    }

    String certificate(String mode, Db.Row b, long branch, long pos, String name, String code, String csr) {
        var r = ask(mode, "/ca/signcsr", Map.of("business_name", name, "business_id", nui(b), "branch_id", branch, "verification_code", code, "pos_id", pos, "application_id", b.get("fiscalAppId"), "csr", csr));
        if (r.text("signed_certificate") == null) throw ApiException.conflict("Përgjigje e papritur nga ATK-ja.");
        return r.text("signed_certificate");
    }
}
