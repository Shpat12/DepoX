package com.marketetos.admin;

import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import com.marketetos.auth.Passwords;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

/** Super Admin: menaxhon marketet dhe abonimet. Nuk i sheh shitjet apo financat e tyre. */
@RestController
@RequestMapping("/api/admin")
@Transactional
public class AdminController {
    private final Db db;
    private final Once once;
    private final BusinessSetup setup;
    private final Passwords passwords;
    private final com.marketetos.auth.MailService mail;

    public AdminController(Db db, Once once, BusinessSetup setup, Passwords passwords, com.marketetos.auth.MailService mail) {
        this.db = db;
        this.once = once;
        this.setup = setup;
        this.passwords = passwords;
        this.mail = mail;
    }

    public record NewBusiness(@NotBlank @Size(max = 120) String name, String phone, String address, @NotBlank String ownerName,
                              @NotNull @Pattern(regexp = "[A-Za-z0-9._@-]{3,60}", message = "3–60 shkronja, numra ose . _ @ -") String username,
                              @NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String password,
                              @Min(0) @Max(12) int trialMonths) {}
    public record Status(@NotNull @Pattern(regexp = "active|suspended") String status) {}
    public record Payment(@Min(1) @Max(60) int months, @NotNull @DecimalMin("0") BigDecimal amount, String note) {}
    /** dropTwoStep: pronari e ka humbur edhe telefonin. */
    public record Reset(@NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String password, Boolean dropTwoStep) {}

    @Access(kind = Kind.SUPER_ADMIN)
    @GetMapping("/businesses")
    public List<Db.Row> list() {
        return db.list("""
                select b.id, b.name, b.phone, b.address, b.status, b.plan, b.paid_until, b.created_at,
                  o.full_name as owner_name, o.username as owner_username, o.last_login_at, coalesce(o.phone, b.phone) as owner_phone, o.email as owner_email, o.totp_secret is not null as owner_two_step,
                  (select count(*) from stores s where s.business_id = b.id and s.active) as stores,
                  (select count(*) from users u where u.business_id = b.id and u.active) as users,
                  (select max(last_seen) from sessions x where x.business_id = b.id) as last_seen
                from businesses b left join lateral (select * from users u where u.business_id = b.id and u.kind = 'owner' order by created_at limit 1) o on true
                order by b.created_at desc""");
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @PostMapping("/businesses")
    public Map<String, Object> create(@Valid @RequestBody NewBusiness in) {
        return once.run(() -> {
            UUID id = setup.create(in.name().trim(), in.phone(), in.address(), "standard",
                    LocalDate.now().plusMonths(Math.max(in.trialMonths(), 0)), in.ownerName().trim(), in.username(), passwords.hash(in.password(), in.username()), true);
            return Map.of("id", id);
        });
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @PutMapping("/businesses/{id}/status")
    public Map<String, Object> status(@PathVariable UUID id, @Valid @RequestBody Status in) {
        if (db.exec("update businesses set status = :s where id = :id", "s", in.status(), "id", id) == 0) throw ApiException.notFound("Marketi nuk u gjet.");
        if (in.status().equals("suspended")) db.exec("delete from sessions where business_id = :id", "id", id);
        return Map.of("ok", true);
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @GetMapping("/businesses/{id}/payments")
    public List<Db.Row> payments(@PathVariable UUID id) {
        return db.list("select months, amount, note, paid_until, created_at from subscription_payments where business_id = :id order by created_at desc", "id", id);
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @PostMapping("/businesses/{id}/payments")
    public Map<String, Object> pay(@PathVariable UUID id, @Valid @RequestBody Payment in) {
        return once.run(() -> {
            // Muajt shtohen mbi datën ekzistuese nëse abonimi ende vlen, përndryshe nga sot.
            var b = db.one("""
                    update businesses set paid_until = (greatest(coalesce(paid_until, current_date), current_date) + make_interval(months => :m))::date
                    where id = :id returning paid_until""", "m", in.months(), "id", id);
            db.exec("insert into subscription_payments (business_id, months, amount, note, paid_until, created_by) values (:b, :m, :a, :n, :p, :u)",
                    "b", id, "m", in.months(), "a", in.amount(), "n", in.note(), "p", b.get("paidUntil"), "u", Ctx.user().id());
            return Map.of("paidUntil", b.get("paidUntil"));
        });
    }

    @Access(kind = Kind.SUPER_ADMIN)
    @PostMapping("/businesses/{id}/reset-owner")
    public Map<String, Object> resetOwner(@PathVariable UUID id, @Valid @RequestBody Reset in) {
        boolean drop = Boolean.TRUE.equals(in.dropTwoStep());
        var o = db.one("select id, username, email from users where business_id = :b and kind = 'owner' order by created_at limit 1", "b", id);
        db.exec("update users set password_hash = :h, must_change_password = true, temp_until = now() + interval '3 days', failed_logins = 0, locked_until = null, active = true"
                + (drop ? ", totp_secret = null, totp_pending = null, totp_codes = '{}'" : "") + " where id = :u", "h", passwords.hash(in.password(), o.str("username")), "u", o.id("id"));
        db.exec("delete from sessions where user_id = :u", "u", o.id("id"));
        String what = "Vendosi fjalëkalim të përkohshëm për pronarin" + (drop ? " dhe fiku kyçjen me dy hapa" : "");
        db.exec("insert into audit_log (business_id, user_id, user_name, action, entity_id, summary) values (:b, :a, 'Super Admin', 'staff.password', :u, :t)", "b", id, "a", Ctx.user().id(), "u", o.id("id"), "t", what);
        mail.later(o.str("email"), "Administratori rivendosi fjalëkalimin", "Llogaria «" + o.str("username") + "» mori fjalëkalim të përkohshëm nga administratori" + (drop ? ", dhe kyçja me dy hapa u fik" : "") + ".\n\nNëse nuk e kërkuat ju, telefononi menjëherë administratorin.");
        return Map.of("username", o.str("username"));
    }
}
