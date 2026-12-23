package com.marketetos.admin;

import com.marketetos.auth.*;
import com.marketetos.core.*;
import com.marketetos.core.Access.Kind;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.web.bind.annotation.*;

import java.util.*;

/** Shërbimi i email-it. Vendoset gjatë krijimit të serverit, para se Super Admin-i ta ketë lidhur telefonin. */
@RestController
@RequestMapping("/api/admin/mail")
public class MailController {
    private final MailService mail;
    private final Reauth reauth;

    public MailController(MailService mail, Reauth reauth) {
        this.mail = mail;
        this.reauth = reauth;
    }

    public record Settings(@NotBlank @Size(max = 200) @Pattern(regexp = "[A-Za-z0-9.:-]+", message = "nuk duket si adresë serveri") String host, @Min(1) @Max(65535) int port, @NotNull @Pattern(regexp = "starttls|tls|none") String security,
                           @Size(max = 200) String username, @Size(max = 500) String secret, @NotNull @Size(max = 254) @Pattern(regexp = MailService.ADDRESS, message = "nuk duket si adresë email-i") String sender,
                           @NotBlank @Size(max = 72) String password) {}

    private static void admin() {
        if (!Ctx.user().superAdmin() || Ctx.user().mustChangePassword()) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
    }

    @Access(kind = Kind.SIGNED_IN)
    @GetMapping
    public Map<String, Object> get() {
        admin();
        return mail.settings().<Map<String, Object>>map(s -> Map.of("ready", true, "host", s.host(), "port", s.port(), "security", s.security(), "username", s.username(), "sender", s.sender())).orElse(Map.of("ready", false));
    }

    @Access(kind = Kind.SIGNED_IN)
    @PutMapping
    public Map<String, Object> put(@Valid @RequestBody Settings in, HttpServletRequest req) {
        admin();
        reauth.admin(in.password(), req);
        String user = in.username() == null ? "" : in.username().trim(), secret = in.secret() == null ? "" : in.secret();
        if (secret.isEmpty() && !user.isEmpty())
            // Fjalëkalimi i ruajtur nuk i dërgohet kurrë një serveri tjetër.
            secret = mail.settings().filter(o -> o.host().equalsIgnoreCase(in.host()) && o.port() == in.port() && o.security().equals(in.security()) && o.username().equals(user)).map(MailService.Settings::password)
                    .orElseThrow(() -> ApiException.bad("Shkruani fjalëkalimin e shërbimit të email-it."));
        mail.save(new MailService.Settings(in.host().trim(), in.port(), in.security(), user, secret, in.sender()));
        return Map.of("ok", true);
    }
}
