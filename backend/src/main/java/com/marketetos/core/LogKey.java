package com.marketetos.core;

import org.slf4j.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import javax.crypto.*;
import javax.crypto.spec.*;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.util.*;

/**
 * Çelësi i historisë. Rri në një dosje jashtë databazës: kush e merr ose e ndryshon databazën, as nuk e lexon historinë,
 * as nuk mund ta ndreqë zinxhirin. Pas një rikthimi në server tjetër dosja ka edhe çelësat e mëparshëm.
 */
@Component
public class LogKey {
    private static final Logger log = LoggerFactory.getLogger(LogKey.class);
    private static final String MARK = "h1:";
    private static final SecureRandom RANDOM = new SecureRandom();

    private record Pair(SecretKeySpec text, SecretKeySpec seal) {}

    private final Map<String, Pair> keys = new HashMap<>();
    /** Null kur dosja nuk shkruhet: programi punon, por historia mbetet e hapur dhe kontrolli e thotë këtë. */
    private String current;

    public LogKey(@Value("${app.log-key-dir}") String dir) {
        Path d = Path.of(dir);
        try {
            Files.createDirectories(d);
            FileTime newest = null;
            try (var files = Files.newDirectoryStream(d, "*.celesi")) {
                for (Path f : files) {
                    String id = add(Base64.getDecoder().decode(Files.readString(f).trim()));
                    var at = new FileTime(Files.getLastModifiedTime(f).toMillis());
                    if (newest == null || at.ms() > newest.ms()) {
                        newest = at;
                        current = id;
                    }
                }
            }
            if (current == null) {
                byte[] k = new byte[32];
                RANDOM.nextBytes(k);
                String id = add(k);
                Path f = d.resolve(id + ".celesi"), part = d.resolve(id + ".part");
                Files.writeString(part, Base64.getEncoder().encodeToString(k));
                part.toFile().setReadable(false, false);
                part.toFile().setReadable(true, true);
                Files.move(part, f, StandardCopyOption.ATOMIC_MOVE);
                current = id;
            }
        } catch (IOException | IllegalArgumentException | GeneralSecurityException e) {
            log.error("Çelësi i historisë nuk u hap te {}: historia nuk enkriptohet. {}", d, e.toString());
            current = null;
        }
    }

    private record FileTime(long ms) {}

    private String add(byte[] k) throws GeneralSecurityException {
        if (k.length != 32) throw new IllegalArgumentException("Çelës i dëmtuar");
        String id = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(k), 0, 4);
        keys.put(id, new Pair(new SecretKeySpec(mac(k, "teksti"), "AES"), new SecretKeySpec(mac(k, "zinxhiri"), "HmacSHA256")));
        return id;
    }

    private static byte[] mac(byte[] key, String text) throws GeneralSecurityException {
        Mac m = Mac.getInstance("HmacSHA256");
        m.init(new SecretKeySpec(key, "HmacSHA256"));
        return m.doFinal(text.getBytes(StandardCharsets.UTF_8));
    }

    public boolean ready() { return current != null; }

    static boolean closed(String s) { return s.startsWith(MARK); }

    public String close(String text) {
        if (current == null || closed(text)) return text;
        try {
            byte[] iv = new byte[12];
            RANDOM.nextBytes(iv);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, keys.get(current).text(), new GCMParameterSpec(128, iv));
            byte[] body = c.doFinal(text.getBytes(StandardCharsets.UTF_8)), all = Arrays.copyOf(iv, 12 + body.length);
            System.arraycopy(body, 0, all, 12, body.length);
            return MARK + current + ":" + Base64.getEncoder().encodeToString(all);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    /** Rreshtat e vjetër të hapur kthehen siç janë. */
    public String open(String stored) {
        if (stored == null || !closed(stored)) return stored;
        try {
            String[] p = stored.split(":", 3);
            Pair k = keys.get(p[1]);
            if (k == null) return "[Çelësi i këtij rreshti mungon]";
            byte[] all = Base64.getDecoder().decode(p[2]);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, k.text(), new GCMParameterSpec(128, all, 0, 12));
            return new String(c.doFinal(all, 12, all.length - 12), StandardCharsets.UTF_8);
        } catch (GeneralSecurityException | RuntimeException e) {
            return "[Rreshti është dëmtuar]";
        }
    }

    String seal(String text) { return current + ":" + seal(current, text); }

    /** A është [seal] shenja e këtij teksti, me çelësin që e ka bërë. */
    boolean matches(String seal, String text) {
        int i = seal.indexOf(':');
        return i > 0 && keys.containsKey(seal.substring(0, i)) && MessageDigest.isEqual(seal.substring(i + 1).getBytes(StandardCharsets.US_ASCII), seal(seal.substring(0, i), text).getBytes(StandardCharsets.US_ASCII));
    }

    private String seal(String id, String text) {
        try {
            Mac m = Mac.getInstance("HmacSHA256");
            m.init(keys.get(id).seal());
            return HexFormat.of().formatHex(m.doFinal(text.getBytes(StandardCharsets.UTF_8)));
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }
}
