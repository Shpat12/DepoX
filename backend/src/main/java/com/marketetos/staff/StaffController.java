package com.marketetos.staff;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import com.marketetos.auth.Passwords;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/**
 * Punëtorët, rolet dhe privilegjet. Rregulla kryesore: askush nuk mund të japë një privilegj që nuk e ka vetë,
 * nuk mund ta ndryshojë veten dhe as një llogari me më shumë privilegje se ai.
 */
@RestController
@RequestMapping("/api/staff")
@Transactional
public class StaffController {
    private final Db db;
    private final Audit audit;
    private final Passwords passwords;

    public StaffController(Db db, Audit audit, Passwords passwords) {
        this.db = db;
        this.audit = audit;
        this.passwords = passwords;
    }

    public record User(@NotBlank @Size(max = 120) String fullName, @NotNull @Pattern(regexp = "[A-Za-z0-9._@-]{3,60}", message = "3–60 shkronja, numra ose . _ @ -") String username,
                       String phone, @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String password, boolean active, boolean allStores,
                       @NotNull List<UUID> storeIds, @NotNull List<UUID> roleIds, @NotNull List<String> granted, @NotNull List<String> denied, Boolean twoStepRequired) {}
    public record Role(@NotBlank @Size(max = 60) String name, @NotNull List<String> permissions) {}

    @Access(Perm.STAFF)
    @GetMapping("/permissions")
    public List<Map<String, String>> permissions() {
        return Arrays.stream(Perm.values()).map(p -> Map.of("key", p.key, "group", p.group, "label", p.label)).toList();
    }

    @Access({Perm.STAFF, Perm.SALES_VIEW, Perm.AUDIT})
    @GetMapping("/names")
    public List<Db.Row> names() { return db.list("select id, full_name as name from users order by full_name"); }

    @Access(Perm.STAFF)
    @GetMapping
    public List<Db.Row> list() {
        return db.list("""
                select u.id, u.kind, u.full_name, u.username, u.phone, u.staff_no, u.active, u.all_stores, u.granted, u.denied, u.last_login_at, u.two_step_required, u.totp_secret is not null as two_step,
                  coalesce((select array_agg(role_id) from user_roles r where r.user_id = u.id), '{}') as role_ids,
                  coalesce((select array_agg(store_id) from user_stores s where s.user_id = u.id), '{}') as store_ids
                from users u order by u.kind, u.active desc, u.full_name""");
    }

    private Set<String> effective(List<UUID> roleIds, List<String> granted, List<String> denied) {
        Set<String> perms = new TreeSet<>();
        var roles = db.list("select permissions from roles where id = any(:r)", "r", roleIds.toArray(UUID[]::new));
        if (roles.size() != Set.copyOf(roleIds).size()) throw ApiException.bad("Roli nuk u gjet.");
        roles.forEach(r -> perms.addAll(r.strings("permissions")));
        perms.addAll(granted);
        denied.forEach(perms::remove);
        return perms;
    }

    private void checkGrant(Collection<String> perms) {
        if (!Perm.ALL.containsAll(perms)) throw ApiException.bad("Privilegj i panjohur.");
        if (!Ctx.user().permissions().containsAll(perms)) throw ApiException.forbidden("Nuk mund të jepni privilegje që nuk i keni vetë.");
    }

    private void checkInput(User in) {
        // Kontrollohen edhe rolet e plota: një privilegj i hequr sot mund të rikthehet nesër nga dikush tjetër.
        checkGrant(effective(in.roleIds(), in.granted(), List.of()));
        if (!Perm.ALL.containsAll(in.denied())) throw ApiException.bad("Privilegj i panjohur.");
        if (in.allStores() && !Ctx.user().owner() && !db.one("select all_stores from users where id = :u", "u", Ctx.user().id()).bool("allStores"))
            throw ApiException.forbidden("Nuk mund të jepni qasje në pika që nuk i keni vetë.");
        in.storeIds().forEach(Ctx::store);
        if (!in.allStores() && in.storeIds().isEmpty()) throw ApiException.bad("Zgjidhni së paku një pikë shitjeje.");
    }

    @Access(Perm.STAFF)
    @PostMapping
    public Map<String, Object> add(@Valid @RequestBody User in) {
        if (in.password() == null) throw ApiException.bad("Vendosni një fjalëkalim fillestar.");
        checkInput(in);
        UUID id = db.one("""
                insert into users (kind, username, full_name, phone, password_hash, must_change_password, active, all_stores, granted, denied, two_step_required)
                values ('staff', :u, :n, :p, :h, true, :a, :all, :g, :d, :two) returning id""", "u", in.username(), "n", in.fullName().trim(), "p", in.phone(),
                "h", passwords.hash(in.password(), in.username()), "a", in.active(), "all", in.allStores(), "g", in.granted().toArray(String[]::new), "d", in.denied().toArray(String[]::new), "two", Boolean.TRUE.equals(in.twoStepRequired())).id("id");
        links(id, in);
        audit.log("staff.create", null, id, "Regjistroi punëtorin " + in.fullName());
        return Map.of("id", id);
    }

    private void links(UUID id, User in) {
        db.exec("delete from user_roles where user_id = :u", "u", id);
        db.exec("delete from user_stores where user_id = :u", "u", id);
        for (UUID r : Set.copyOf(in.roleIds())) db.exec("insert into user_roles (user_id, role_id) values (:u, :r)", "u", id, "r", r);
        for (UUID s : Set.copyOf(in.storeIds())) db.exec("insert into user_stores (user_id, store_id) values (:u, :s)", "u", id, "s", s);
    }

    @Access(Perm.STAFF)
    @PutMapping("/{id}")
    public Map<String, Object> edit(@PathVariable UUID id, @Valid @RequestBody User in) {
        var old = db.one("select * from users where id = :id for no key update", "id", id);
        if (old.str("kind").equals("owner")) throw ApiException.forbidden("Llogaria e pronarit nuk ndryshohet këtu.");
        if (id.equals(Ctx.user().id())) throw ApiException.forbidden("Nuk mund t'i ndryshoni privilegjet e veta.");
        List<UUID> oldRoles = db.list("select role_id from user_roles where user_id = :u", "u", id).stream().map(r -> r.id("roleId")).toList();
        checkGrant(effective(oldRoles, old.strings("granted"), old.strings("denied")));
        checkInput(in);
        db.exec("update users set full_name = :n, username = :u, phone = :p, active = :a, all_stores = :all, granted = :g, denied = :d, two_step_required = coalesce(:two::boolean, two_step_required) where id = :id",
                "n", in.fullName().trim(), "u", in.username(), "p", in.phone(), "a", in.active(), "all", in.allStores(),
                "g", in.granted().toArray(String[]::new), "d", in.denied().toArray(String[]::new), "two", in.twoStepRequired(), "id", id);
        links(id, in);
        if (in.password() != null) {
            db.exec("update users set password_hash = :h, must_change_password = true, failed_logins = 0, locked_until = null, totp_secret = null, totp_pending = null, totp_codes = '{}' where id = :id", "h", passwords.hash(in.password(), in.username()), "id", id);
            audit.log("staff.password", null, id, "Vendosi fjalëkalim të ri për " + in.fullName());
        }
        if (!in.active() || in.password() != null) db.exec("delete from sessions where user_id = :u", "u", id);
        if (!in.active()) com.marketetos.copy.LanController.rotate(db);
        audit.log("staff.update", null, id, (in.active() ? "Ndryshoi llogarinë ose privilegjet e " : "Çaktivizoi llogarinë e ") + in.fullName());
        return Map.of("ok", true);
    }

    @Access(Perm.STAFF)
    @GetMapping("/roles")
    public List<Db.Row> roles() {
        return db.list("select r.id, r.name, r.permissions, (select count(*) from user_roles u where u.role_id = r.id) as users from roles r order by r.name");
    }

    @Access(Perm.STAFF)
    @PostMapping("/roles")
    public Map<String, Object> addRole(@Valid @RequestBody Role in) {
        checkGrant(in.permissions());
        UUID id = db.one("insert into roles (name, permissions) values (:n, :p) returning id", "n", in.name().trim(), "p", in.permissions().toArray(String[]::new)).id("id");
        audit.log("role.create", null, id, "Krijoi rolin " + in.name());
        return Map.of("id", id);
    }

    private Db.Row editableRole(UUID id) {
        var old = db.one("select name, permissions from roles where id = :id for no key update", "id", id);
        checkGrant(old.strings("permissions"));
        if (db.find("select user_id from user_roles where role_id = :r and user_id = :u", "r", id, "u", Ctx.user().id()).isPresent())
            throw ApiException.forbidden("Nuk mund ta ndryshoni një rol që e keni vetë.");
        return old;
    }

    @Access(Perm.STAFF)
    @PutMapping("/roles/{id}")
    public Map<String, Object> editRole(@PathVariable UUID id, @Valid @RequestBody Role in) {
        editableRole(id);
        checkGrant(in.permissions());
        db.exec("update roles set name = :n, permissions = :p where id = :id", "n", in.name().trim(), "p", in.permissions().toArray(String[]::new), "id", id);
        audit.log("role.update", null, id, "Ndryshoi rolin " + in.name());
        return Map.of("ok", true);
    }

    @Access(Perm.STAFF)
    @DeleteMapping("/roles/{id}")
    public Map<String, Object> removeRole(@PathVariable UUID id) {
        var r = editableRole(id);
        if (db.find("select user_id from user_roles where role_id = :r", "r", id).isPresent()) throw ApiException.conflict("Ky rol përdoret nga punëtorë.");
        db.exec("delete from roles where id = :id", "id", id);
        audit.log("role.delete", null, id, "Fshiu rolin " + r.str("name"));
        return Map.of("ok", true);
    }
}
