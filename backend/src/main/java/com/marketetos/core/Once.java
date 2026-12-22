package com.marketetos.core;

import jakarta.servlet.http.HttpServletRequest;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;
import tools.jackson.databind.ObjectMapper;

import java.time.*;
import java.time.format.DateTimeParseException;
import java.util.*;
import java.util.function.Supplier;

/**
 * Një veprim kryhet vetëm një herë edhe nëse pajisja e dërgon disa herë: çelësi ruhet në të njëjtin transaksion me veprimin,
 * dhe dërgimi i dytë merr përgjigjen e të parit.
 */
@Component
public class Once {
    private static final Duration OLDEST = Duration.ofDays(45);
    /** Përgjigjet e ruajtura janë tonat: kufijtë e tekstit që vjen nga jashtë nuk vlejnë për to. */
    private static final ObjectMapper SAVED = new ObjectMapper();
    private final Db db;
    private final ObjectMapper json;

    public Once(Db db, ObjectMapper json) {
        this.db = db;
        this.json = json;
    }

    private static String header(String name) {
        return RequestContextHolder.getRequestAttributes() instanceof ServletRequestAttributes a ? a.getRequest().getHeader(name) : null;
    }

    private static UUID key() {
        String k = header("Idempotency-Key");
        try {
            return k == null ? null : UUID.fromString(k);
        } catch (IllegalArgumentException e) {
            throw ApiException.bad("Çelësi i veprimit është i pavlefshëm.");
        }
    }

    @SuppressWarnings("unchecked")
    public Map<String, Object> run(Supplier<Map<String, Object>> action) {
        UUID key = key();
        if (key == null) return action.get();
        HttpServletRequest req = ((ServletRequestAttributes) RequestContextHolder.currentRequestAttributes()).getRequest();
        String path = req.getMethod() + " " + req.getRequestURI();
        // Dërgimi i dytë pret këtu derisa i pari të mbarojë.
        if (db.exec("insert into idempotency (key, path) values (:k, :p) on conflict do nothing", "k", key, "p", path) == 0) {
            var old = db.one("select path, response from idempotency where key = :k", "k", key);
            if (!old.str("path").equals(path)) throw ApiException.conflict("Ky çelës i takon një veprimi tjetër.");
            return SAVED.readValue(old.str("response"), Map.class);
        }
        Map<String, Object> out = action.get();
        db.exec("update idempotency set response = :r where key = :k", "r", json.writeValueAsString(out), "k", key);
        return out;
    }

    /** Koha kur veprimi ka ndodhur vërtet: e dërgon vetëm pajisja që punoi pa internet. */
    public static Optional<Instant> late() {
        String h = header("Happened-At");
        if (h == null) return Optional.empty();
        try {
            Instant t = Instant.parse(h), now = Instant.now();
            return t.isAfter(now.minusSeconds(1)) ? Optional.empty() : Optional.of(t.isBefore(now.minus(OLDEST)) ? now.minus(OLDEST) : t);
        } catch (DateTimeParseException e) {
            throw ApiException.bad("Koha e veprimit është e pavlefshme.");
        }
    }

    public static Instant at() { return late().orElseGet(Instant::now); }

    @Scheduled(cron = "0 23 4 * * *")
    void cleanup() { db.exec("delete from idempotency where created_at < now() - interval '90 days'"); }
}
