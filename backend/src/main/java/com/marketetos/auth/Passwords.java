package com.marketetos.auth;

import com.marketetos.core.ApiException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;

import java.nio.charset.StandardCharsets;
import java.util.Set;

/** I vetmi vend ku pranohet një fjalëkalim i ri. */
@Component
public class Passwords {
    private static final Set<String> COMMON = Set.of("12345678", "123456789", "1234567890", "87654321", "0123456789", "11223344", "12341234", "123123123", "1q2w3e4r", "1qaz2wsx",
            "password", "password1", "password123", "passw0rd", "p@ssw0rd", "qwertyui", "qwertyuiop", "qwerty123", "qwertz123", "asdfghjkl", "iloveyou", "welcome1", "admin123", "admin1234", "administrator", "letmein1",
            "fjalekalimi", "fjalekalimi1", "fjalekalimi123", "fjalëkalimi", "marketi1", "marketi123", "marketetos", "marketetos1", "shqiperia", "shqiperia1", "shqipëria", "kosova123", "kosova2008", "prishtina", "prishtina1", "tirana123", "pronari1", "pronari123", "arketari", "arketari1", "demo1234", "abcd1234", "abc12345", "a1234567", "test1234");
    private final PasswordEncoder encoder;

    public Passwords(PasswordEncoder encoder) { this.encoder = encoder; }

    public String hash(String password, String username) {
        // BCrypt lexon vetëm 72 bajtët e parë; «ë» dhe «ç» zënë nga dy.
        if (password.getBytes(StandardCharsets.UTF_8).length > 72) throw ApiException.bad("Fjalëkalimi është shumë i gjatë.");
        if (weak(password, username)) throw ApiException.bad("Ky fjalëkalim gjendet lehtë. Zgjidhni një tjetër, p.sh. tri fjalë të rastit.");
        return encoder.encode(password);
    }

    /** I përkohshëm, p.sh. «k7mp-x3dn-w9ta»: lehtë për ta shkruar, pa shenja që ngatërrohen (0/o, 1/l). */
    public static String random() {
        String abc = "abcdefghjkmnpqrstuvwxyz23456789";
        var rnd = new java.security.SecureRandom();
        var s = new StringBuilder();
        for (int i = 0; i < 12; i++) s.append(i > 0 && i % 4 == 0 ? "-" : "").append(abc.charAt(rnd.nextInt(abc.length())));
        return s.toString();
    }

    public static boolean weak(String password, String username) {
        String p = password.toLowerCase();
        return p.length() < 8 || COMMON.contains(p) || p.chars().distinct().count() < 4 || username != null && p.replaceAll("[^\\p{L}]", "").equals(username.toLowerCase().replaceAll("[^\\p{L}]", "")) && !p.replaceAll("[^\\p{L}]", "").isEmpty();
    }
}
