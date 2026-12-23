package com.marketetos.auth;

import com.marketetos.core.*;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;

import java.util.UUID;

/** Fjalëkalimi kërkohet përsëri për veprimet e ndjeshme: një pajisje e lënë hapur nuk mjafton. */
@Component
public class Reauth {
    private final Db db;
    private final PasswordEncoder encoder;
    private final LoginGuard guard;

    public Reauth(Db db, PasswordEncoder encoder, LoginGuard guard) {
        this.db = db;
        this.encoder = encoder;
        this.guard = guard;
    }

    /** Pa fshirë numrin e tentimeve: thirrësi e bën këtë vetëm kur edhe kontrollet e tjera kaluan. */
    void check(String password, HttpServletRequest req) {
        UUID id = Ctx.user().id();
        // Një pajisje e lënë hapur nuk duhet të shërbejë për ta gjetur fjalëkalimin.
        if (guard.attempt(req.getRemoteAddr(), "" + id)) throw LoginGuard.locked();
        if (!encoder.matches(password, db.one("select password_hash from users where id = :id", "id", id).str("passwordHash"))) throw ApiException.bad("Fjalëkalimi aktual është i gabuar.");
    }

    /** Vetëm pronari, me fjalëkalimin e tij. */
    public void owner(String password, HttpServletRequest req) {
        if (!Ctx.user().owner()) throw ApiException.forbidden("Këtë e bën vetëm pronari.");
        check(password, req);
        guard.success(req.getRemoteAddr(), "" + Ctx.user().id());
    }

    /** Super Admin-i, me fjalëkalimin e tij. */
    public void admin(String password, HttpServletRequest req) {
        check(password, req);
        guard.success(req.getRemoteAddr(), "" + Ctx.user().id());
    }
}
