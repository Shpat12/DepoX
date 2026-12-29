package com.marketetos.core;

import org.apache.tomcat.util.http.InvalidParameterException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.dao.PermissionDeniedDataAccessException;
import org.springframework.dao.TransientDataAccessException;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.ErrorResponse;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.multipart.MultipartException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

import java.util.Map;

@RestControllerAdvice
public class ErrorHandler {
    private static final Logger log = LoggerFactory.getLogger(ErrorHandler.class);

    private static ResponseEntity<Object> body(int status, String code, String message) {
        return ResponseEntity.status(status).body(Map.of("code", code, "message", message));
    }

    @ExceptionHandler
    ResponseEntity<Object> api(ApiException e) { return body(e.status, e.code, e.getMessage()); }

    @ExceptionHandler
    ResponseEntity<Object> invalid(MethodArgumentNotValidException e) {
        var f = e.getBindingResult().getFieldError();
        return body(400, "invalid", f == null ? "Të dhëna të pavlefshme." : "Fusha «" + f.getField() + "»: " + f.getDefaultMessage());
    }

    @ExceptionHandler({HttpMessageNotReadableException.class, MethodArgumentTypeMismatchException.class})
    ResponseEntity<Object> unreadable(Exception e) { return body(400, "invalid", "Të dhëna të pavlefshme."); }

    @ExceptionHandler
    ResponseEntity<Object> duplicate(DuplicateKeyException e) { return body(409, "duplicate", "Kjo e dhënë ekziston tashmë."); }

    @ExceptionHandler
    ResponseEntity<Object> integrity(DataIntegrityViolationException e) {
        log.warn("Shkelje integriteti: {}", e.getMostSpecificCause().getMessage());
        return body(400, "invalid", "Të dhëna të pavlefshme ose të palidhura me këtë market.");
    }

    /** Databaza vetë e ndaloi një rresht të një marketi tjetër: për të huajin ai rresht nuk ekziston. */
    @ExceptionHandler
    ResponseEntity<Object> foreign(PermissionDeniedDataAccessException e) {
        log.warn("Tentim mbi të dhënat e një marketi tjetër: {}", e.getMostSpecificCause().getMessage());
        return body(404, "not_found", "E dhëna nuk u gjet.");
    }

    @ExceptionHandler({MultipartException.class, InvalidParameterException.class})
    ResponseEntity<Object> malformed(Exception e) { return body(400, "invalid", "Kërkesë e pavlefshme."); }

    /** Bllokime të përkohshme në databazë: klienti mund të provojë përsëri. */
    @ExceptionHandler
    ResponseEntity<Object> busy(TransientDataAccessException e) { return body(503, "busy", "Sistemi është i zënë, provoni përsëri."); }

    /** Databaza nuk përgjigjet, ose serverit i mbaroi disku: 503, që arka të vazhdojë pa server dhe ta dërgojë më vonë. */
    @ExceptionHandler({org.springframework.transaction.CannotCreateTransactionException.class, org.springframework.dao.NonTransientDataAccessResourceException.class, org.springframework.jdbc.UncategorizedSQLException.class, org.springframework.transaction.TransactionSystemException.class})
    ResponseEntity<Object> down(Exception e) {
        String state = "";
        for (Throwable t = e; t != null; t = t.getCause()) if (t instanceof java.sql.SQLException s && s.getSQLState() != null) state = s.getSQLState();
        // 08 lidhja, 53 pa vend ose pa lidhje të lira, 57 po ndalet, 58 gabim i diskut, 25006 vetëm lexim.
        if (e instanceof org.springframework.jdbc.UncategorizedSQLException && !state.matches("(08|53|57|58).*|25006")) return other(e);
        log.error("Databaza nuk punon ({}): {}", state, e.getMessage());
        return body(503, "busy", "Serveri nuk punon për momentin. Provoni përsëri.");
    }

    @ExceptionHandler
    ResponseEntity<Object> other(Exception e) {
        if (e instanceof ErrorResponse r) return body(r.getStatusCode().value(), "error", "Kërkesa nuk u pranua.");
        log.error("Gabim i papritur", e);
        return body(500, "server_error", "Ndodhi një gabim. Provoni përsëri.");
    }
}
