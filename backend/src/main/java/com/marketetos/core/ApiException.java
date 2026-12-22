package com.marketetos.core;

public class ApiException extends RuntimeException {
    public final int status;
    public final String code;

    public ApiException(int status, String code, String message) {
        super(message);
        this.status = status;
        this.code = code;
    }

    public static ApiException bad(String m) { return new ApiException(400, "bad_request", m); }
    public static ApiException notFound(String m) { return new ApiException(404, "not_found", m); }
    public static ApiException conflict(String m) { return new ApiException(409, "conflict", m); }
    public static ApiException forbidden(String m) { return new ApiException(403, "forbidden", m); }
    public static ApiException unauthorized() { return new ApiException(401, "unauthorized", "Duhet të kyçeni."); }
}
