package com.marketetos.admin;

import com.marketetos.auth.Passwords;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;

import java.sql.*;

/**
 * Kur Super Admin-i ka humbur fjalëkalimin dhe telefonin: {@code docker compose exec app java -jar app.jar rikthe-admin}.
 * E bën vetëm ai që ka qasje te vetë serveri. Nuk nis serverin e dytë, vetëm ndryshon llogarinë.
 */
public final class AdminRescue {
    private AdminRescue() {}

    private static String env(String k, String or) {
        String v = System.getenv(k);
        return v == null || v.isBlank() ? or : v;
    }

    public static void run() {
        String password = Passwords.random();
        try (var c = DriverManager.getConnection(env("DB_URL", "jdbc:postgresql://localhost:5432/marketetos"), env("DB_USER", "marketetos"), env("DB_PASSWORD", "marketetos"))) {
            c.setAutoCommit(false);
            try (var up = c.prepareStatement("""
                    update users set password_hash = ?, must_change_password = true, temp_until = now() + interval '1 day', active = true, failed_logins = 0, locked_until = null,
                      totp_secret = null, totp_pending = null, totp_codes = '{}'
                    where id = (select id from users where kind = 'super_admin' order by created_at limit 1) returning id, username""")) {
                up.setString(1, new BCryptPasswordEncoder(11).encode(password));
                ResultSet r = up.executeQuery();
                if (!r.next()) {
                    System.out.println("Ky server nuk ka ende Super Admin. Hapni aplikacionin dhe krijojeni me kodin e instalimit.");
                    return;
                }
                try (var out = c.prepareStatement("delete from sessions where user_id = ?")) {
                    out.setObject(1, r.getObject("id"));
                    out.execute();
                }
                String user = r.getString("username");
                c.commit();
                System.out.println("Përdoruesi:   " + user + "\nFjalëkalimi:  " + password + "\n\nVlen 24 orë. Në kyçje zgjidhni fjalëkalim të ri dhe lidhni përsëri telefonin.");
            }
        } catch (SQLException e) {
            System.err.println("Databaza nuk u hap: " + e.getMessage());
            System.exit(1);
        }
    }
}
