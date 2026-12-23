package com.marketetos.auth;

import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

/** Krijimi i Super Adminit në një server të ri, me kodin që shfaqet vetëm te vetë serveri. */
@RestController
@RequestMapping("/api/auth/setup")
public class SetupController {
    private final Db db;
    private final Setup setup;
    private final Passwords passwords;
    private final SessionService sessions;
    private final LoginGuard guard;

    public SetupController(Db db, Setup setup, Passwords passwords, SessionService sessions, LoginGuard guard) {
        this.db = db;
        this.setup = setup;
        this.passwords = passwords;
        this.sessions = sessions;
        this.guard = guard;
    }

    public record First(@NotBlank @Size(max = 40) String code, @NotNull @Pattern(regexp = "[A-Za-z0-9._@-]{3,60}", message = "3–60 shkronja, numra ose . _ @ -") String username,
                        @NotNull @Size(min = 8, max = 72, message = "duhet të ketë së paku 8 shenja") String password) {}

    @Access(kind = Kind.PUBLIC)
    @PostMapping
    public Map<String, Object> create(@Valid @RequestBody First in, HttpServletRequest req) {
        if (!setup.open()) throw ApiException.conflict("Ky server e ka tashmë Super Adminin. Kyçuni.");
        if (guard.attempt(req.getRemoteAddr(), "setup|")) throw LoginGuard.locked();
        synchronized (setup) {
            if (!setup.open()) throw ApiException.conflict("Ky server e ka tashmë Super Adminin. Kyçuni.");
            if (!setup.matches(in.code())) throw ApiException.bad("Kodi i instalimit është i gabuar. Ai shfaqet te serveri.");
            var u = db.find("""
                    insert into users (kind, username, full_name, password_hash) select 'super_admin', :u, 'Super Admin', :h
                    where not exists (select from users where kind = 'super_admin') returning id""", "u", in.username(), "h", passwords.hash(in.password(), in.username()));
            setup.close();
            guard.success(req.getRemoteAddr(), "setup|");
            return Map.of("token", sessions.create(u.orElseThrow(() -> ApiException.conflict("Ky server e ka tashmë Super Adminin. Kyçuni.")).id("id"), null, req.getHeader("User-Agent")));
        }
    }
}
