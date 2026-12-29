package com.marketetos.copy;

import com.marketetos.auth.Reauth;
import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/**
 * Kopja e çelësit të çdo pajisjeje. Të dhënat në pajisje janë të enkriptuara; nëse çelësi i saj humb,
 * pronari e merr këtu dhe shitjet e padërguara nuk humbasin.
 */
@RestController
@RequestMapping("/api/devices")
@Transactional
public class DeviceController {
    private static final int MOST = 300;
    private final Db db;
    private final Audit audit;
    private final Reauth reauth;

    public DeviceController(Db db, Audit audit, Reauth reauth) {
        this.db = db;
        this.audit = audit;
        this.reauth = reauth;
    }

    public record Device(@NotBlank @Size(max = 80) String name, @NotNull @Pattern(regexp = "[A-Za-z0-9+/]{43}=") String secret, @Pattern(regexp = "[0-9A-Za-z. ()-]{1,40}") String version) {}
    public record Password(@NotBlank @Size(max = 72) String password) {}
    public record Encryption(@NotBlank @Size(max = 72) String password, boolean on) {}

    /** Çelësi i ruajtur nuk ndryshohet kurrë: përndryshe një punëtor do t'ia prishte pronarit rikthimin. */
    @Access
    @PutMapping("/{id}")
    public Map<String, Object> save(@PathVariable UUID id, @Valid @RequestBody Device in) {
        String name = in.name().trim(), v = in.version();
        var old = db.find("select name, app_version from devices where id = :id", "id", id);
        if (old.isEmpty()) {
            if (db.one("select count(*) as n from devices").lng("n") >= MOST) throw ApiException.conflict("Janë regjistruar shumë pajisje. Kontaktoni administratorin.");
            db.exec("insert into devices (id, name, secret, user_id, app_version) values (:id, :n, :s, :u, :v) on conflict do nothing", "id", id, "n", name, "s", in.secret(), "u", Ctx.user().id(), "v", v);
            audit.log("device.add", null, id, "Pajisje e re: " + name + (v == null ? "" : ", versioni " + v));
        } else if (v != null && !v.equals(old.get().str("appVersion"))) {
            db.exec("update devices set app_version = :v, updated_at = now() where id = :id", "v", v, "id", id);
            String before = old.get().str("appVersion");
            audit.log("system.app", null, id, "Aplikacioni te pajisja «" + old.get().str("name") + "»: versioni " + (before == null ? v : before + " → " + v));
        }
        return Map.of("ok", true);
    }

    @Access(Perm.SETTINGS)
    @GetMapping
    public List<Db.Row> list() { return db.list("select d.id, d.name, d.encrypted, d.app_version, d.created_at, u.full_name as user_name from devices d join users u on u.id = d.user_id order by d.created_at desc"); }

    @Access(Perm.SETTINGS)
    @PostMapping("/keys")
    public List<Db.Row> keys(@Valid @RequestBody Password in, HttpServletRequest req) {
        reauth.owner(in.password(), req);
        audit.log("device.keys", null, null, "Mori çelësat e pajisjeve për të hapur të dhëna të kyçura");
        return db.list("select id, name, secret from devices order by created_at desc");
    }

    @Access(Perm.SETTINGS)
    @PostMapping("/{id}/encryption")
    public Map<String, Object> encryption(@PathVariable UUID id, @Valid @RequestBody Encryption in, HttpServletRequest req) {
        reauth.owner(in.password(), req);
        var d = db.one("update devices set encrypted = :e, updated_at = now() where id = :id returning name", "e", in.on(), "id", id);
        audit.log("device.encryption", null, id, (in.on() ? "Ndezi" : "Fiku") + " enkriptimin e të dhënave në pajisjen «" + d.str("name") + "»");
        return Map.of("ok", true);
    }
}
