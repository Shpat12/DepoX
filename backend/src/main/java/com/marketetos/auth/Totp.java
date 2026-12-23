package com.marketetos.auth;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.ByteBuffer;
import java.security.*;
import java.util.*;

/** Kodi 6-shifror që ndryshon çdo 30 sekonda (RFC 6238), i njëjti që japin Google Authenticator dhe të ngjashmet. */
public final class Totp {
    private static final String ABC = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    private static final SecureRandom RANDOM = new SecureRandom();

    private Totp() {}

    /** 160 bit, në Base32 (32 shkronja). */
    static String secret() {
        var b = new StringBuilder();
        for (int i = 0; i < 32; i++) b.append(ABC.charAt(RANDOM.nextInt(32)));
        return b.toString();
    }

    /** Kodet rezervë, për telefonin e humbur. */
    static List<String> spare() {
        var out = new ArrayList<String>();
        for (int i = 0; i < 10; i++) {
            var b = new StringBuilder();
            for (int k = 0; k < 10; k++) b.append(ABC.charAt(RANDOM.nextInt(32)));
            out.add(b.insert(5, '-').toString());
        }
        return out;
    }

    static long now() { return System.currentTimeMillis() / 30_000; }

    public static String code(String secret, long step) {
        byte[] key = new byte[secret.length() * 5 / 8];
        long bits = 0;
        int have = 0, n = 0;
        for (char c : secret.toCharArray()) {
            bits = bits << 5 | ABC.indexOf(c);
            if ((have += 5) >= 8) key[n++] = (byte) (bits >> (have -= 8));
        }
        try {
            Mac mac = Mac.getInstance("HmacSHA1");
            mac.init(new SecretKeySpec(key, "HmacSHA1"));
            byte[] h = mac.doFinal(ByteBuffer.allocate(8).putLong(step).array());
            int v = ByteBuffer.wrap(h, h[19] & 15, 4).getInt() & 0x7fffffff;
            return "%06d".formatted(v % 1_000_000);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    /** Hapi kohor i kodit; pranohet edhe 30 sekonda përpara ose prapa, për orë pak të pasakta. */
    static OptionalLong match(String secret, String code) {
        for (long s = now() - 1; s <= now() + 1; s++)
            if (MessageDigest.isEqual(code(secret, s).getBytes(), code.getBytes())) return OptionalLong.of(s);
        return OptionalLong.empty();
    }
}
