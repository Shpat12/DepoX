package com.marketetos.core;

import com.marketetos.core.Access.Kind;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.web.bind.annotation.*;

import java.net.URI;
import java.net.http.*;
import java.time.*;
import java.util.*;

/**
 * Të dyja adresat e serverit: ajo e rrjetit lokal, me certifikatën e saj, dhe ajo e internetit. Aplikacioni i merr pas kyçjes,
 * përmes lidhjes që tashmë e beson, dhe kalon vetë te tjetra kur njëra nuk përgjigjet.
 */
@RestController
@RequestMapping("/api/addresses")
public class AddressController {
    private final String local, open, source;
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).build();
    private volatile String authority;
    private volatile Instant read = Instant.EPOCH;

    public AddressController(@Value("${app.domain:}") String domain, @Value("${app.lan-address:}") String lan, @Value("${app.public-address:}") String pub, @Value("${app.lan-ca-url:}") String source) {
        String d = host(domain), l = host(lan), p = host(pub);
        this.local = !l.isEmpty() ? l : inside(d) ? d : "";
        this.open = !p.isEmpty() ? p : inside(d) ? "" : d;
        this.source = source;
    }

    private static String host(String s) { return s == null ? "" : s.trim().replaceFirst("^https?://", "").replaceFirst("/.*$", ""); }

    /** Adresë që vlen vetëm brenda rrjetit. «localhost» nuk i vlen askujt tjetër. */
    static boolean inside(String h) {
        String n = h.replaceFirst(":\\d+$", "");
        return n.matches("10\\..*|192\\.168\\..*|172\\.(1[6-9]|2\\d|3[01])\\..*") && n.matches("[\\d.]+") || n.matches(".+\\.(local|lan|internal|home\\.arpa)");
    }

    @Access(kind = Kind.SIGNED_IN)
    @GetMapping
    public Map<String, Object> addresses() {
        var out = new LinkedHashMap<String, Object>();
        String ca = local.isEmpty() ? null : authority();
        out.put("local", ca == null ? null : local);
        out.put("authority", ca);
        out.put("public", open.isEmpty() || open.startsWith("localhost") ? null : open);
        return out;
    }

    private String authority() {
        if (source.isBlank() || Duration.between(read, Instant.now()).toMinutes() < 10) return authority;
        read = Instant.now();
        try {
            var r = http.send(HttpRequest.newBuilder(URI.create(source)).timeout(Duration.ofSeconds(3)).build(), HttpResponse.BodyHandlers.ofString());
            String b = r.body();
            authority = r.statusCode() == 200 && b.length() < 20000 && b.startsWith("-----BEGIN CERTIFICATE-----") && !b.contains("PRIVATE") ? b : null;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (Exception e) {
            // Pa Caddy (p.sh. gjatë zhvillimit) nuk ka adresë lokale me certifikatë.
            authority = null;
        }
        return authority;
    }
}
