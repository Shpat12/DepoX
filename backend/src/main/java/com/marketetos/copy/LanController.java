package com.marketetos.copy;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.security.SecureRandom;
import java.util.*;

/** Çka u duhet pajisjeve për të punuar bashkë pa server: çelësi i marketit dhe adresat e njëra-tjetrës. */
@RestController
@RequestMapping("/api/lan")
@Transactional
public class LanController {
    private static final SecureRandom RANDOM = new SecureRandom();
    private final Db db;

    public LanController(Db db) { this.db = db; }

    public record Here(@NotNull UUID deviceId, @NotNull @Size(max = 12) List<@Pattern(regexp = "\\d{1,3}(\\.\\d{1,3}){3}") String> addresses, @Min(1024) @Max(65535) int port) {}
    public record Ids(@NotNull @Size(max = 3000) List<@NotNull UUID> ids) {}

    private static String fresh() {
        byte[] b = new byte[32];
        RANDOM.nextBytes(b);
        return Base64.getEncoder().encodeToString(b);
    }

    /** Pajisja tregon ku është dhe merr çelësin e të tjerat. */
    @Access
    @PostMapping
    public Map<String, Object> hello(@Valid @RequestBody Here in) {
        db.exec("insert into lan_keys (key) values (:k) on conflict do nothing", "k", fresh());
        db.exec("update devices set lan_addresses = :a, lan_port = :p, seen_at = now() where id = :id", "a", in.addresses().toArray(String[]::new), "p", in.port(), "id", in.deviceId());
        var k = db.one("select key, case when rotated_at > now() - interval '24 hours' then previous end as previous from lan_keys");
        var out = new LinkedHashMap<String, Object>(k);
        out.put("peers", db.list("select id, name, lan_addresses as addresses, lan_port as port from devices where id <> :id and lan_port is not null and seen_at > now() - interval '30 days' order by seen_at desc limit 60", "id", in.deviceId()));
        return out;
    }

    /** Cilat nga këto veprime i ka serveri: pajisja nuk i numëron dy herë. */
    @Access
    @PostMapping("/known")
    public List<UUID> known(@Valid @RequestBody Ids in) {
        if (in.ids().isEmpty()) return List.of();
        return db.list("select key as id from idempotency where key = any(:i) union select id from sales where id = any(:i) union select id from shifts where id = any(:i)", "i", in.ids().toArray(UUID[]::new))
                .stream().map(r -> r.id("id")).toList();
    }

    /** Pas largimit të një punëtori pajisja e tij nuk duhet t'i dëgjojë më të tjerat. */
    public static void rotate(Db db) {
        db.exec("update lan_keys set previous = key, key = :k, rotated_at = now()", "k", fresh());
    }
}
