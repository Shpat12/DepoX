package com.marketetos.core;

import com.marketetos.auth.SessionService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.method.HandlerMethod;
import org.springframework.web.servlet.HandlerInterceptor;

import java.util.Arrays;
import java.util.Set;

@Component
public class AuthInterceptor implements HandlerInterceptor {
    private static final Set<String> SAFE = Set.of("GET", "HEAD", "OPTIONS");
    private final SessionService sessions;

    public AuthInterceptor(SessionService sessions) { this.sessions = sessions; }

    @Override
    public boolean preHandle(HttpServletRequest req, HttpServletResponse res, Object handler) {
        Ctx.clear();
        if (!(handler instanceof HandlerMethod m) || !m.getBeanType().getName().startsWith("com.marketetos.")) return true;
        Access a = m.getMethodAnnotation(Access.class);
        if (a == null) throw ApiException.forbidden("Endpoint pa rregull qasjeje.");
        // CSRF: faqet e tjera nuk mund të dërgojnë këtë header pa CORS, të cilin nuk e lejojmë.
        if (!SAFE.contains(req.getMethod()) && req.getHeader("X-Requested-With") == null) throw ApiException.forbidden("Kërkesë e pavlefshme.");
        if (a.kind() == Access.Kind.PUBLIC) return true;

        CurrentUser u = sessions.authenticate(req).orElseThrow(ApiException::unauthorized);
        if (a.kind() != Access.Kind.SIGNED_IN) {
            if (u.mustChangePassword()) throw new ApiException(403, "must_change_password", "Ndryshoni fjalëkalimin para se të vazhdoni.");
            if (u.superAdmin() != (a.kind() == Access.Kind.SUPER_ADMIN)) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
            if (u.subscriptionExpired() && !SAFE.contains(req.getMethod()))
                throw new ApiException(402, "subscription_expired", "Abonimi ka skaduar. Të dhënat mund t'i shihni, por jo t'i ndryshoni.");
            if (a.value().length > 0 && Arrays.stream(a.value()).noneMatch(u::can)) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
        }
        Ctx.set(u);
        return true;
    }

    @Override
    public void afterCompletion(HttpServletRequest req, HttpServletResponse res, Object handler, Exception ex) { Ctx.clear(); }
}
