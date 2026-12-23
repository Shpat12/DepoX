package com.marketetos.auth;

import org.springframework.stereotype.Component;

import java.nio.charset.StandardCharsets;
import java.security.*;

/** Kodi i instalimit: ekziston vetëm në memorie, derisa të krijohet Super Admin-i. Pa të, kushdo që e gjen serverin i pari do ta merrte. */
@Component
public class Setup {
    private volatile String code;

    public synchronized String start() { return code = Passwords.random(); }

    public boolean open() { return code != null; }

    boolean matches(String given) {
        String c = code;
        return c != null && MessageDigest.isEqual(plain(c), plain(given));
    }

    private static byte[] plain(String s) { return s.toLowerCase().replaceAll("[^a-z0-9]", "").getBytes(StandardCharsets.UTF_8); }

    synchronized void close() { code = null; }
}
