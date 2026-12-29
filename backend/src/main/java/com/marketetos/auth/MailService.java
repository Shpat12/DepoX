package com.marketetos.auth;

import com.marketetos.core.*;
import jakarta.mail.*;
import org.slf4j.*;
import org.springframework.mail.javamail.*;
import org.springframework.mail.*;
import org.springframework.stereotype.Service;

import java.net.InetAddress;
import java.util.*;

/** Dërgon email me shërbimin që ka vendosur Super Admin-i. */
@Service
public class MailService {
    private static final Logger log = LoggerFactory.getLogger(MailService.class);
    public static final String ADDRESS = "[^\\s@<>\"(),;:\\\\]{1,64}@[A-Za-z0-9.-]{1,180}\\.[A-Za-z]{2,24}";
    private final Db db;

    public MailService(Db db) { this.db = db; }

    public record Settings(String host, int port, String security, String username, String password, String sender) {}

    public Optional<Settings> settings() {
        return db.find("select * from mail_settings").map(r -> new Settings(r.str("host"), (int) r.lng("port"), r.str("security"), r.str("username"), r.str("password"), r.str("sender")));
    }

    public boolean ready() { return settings().isPresent(); }

    /** Lidhet dhe hyn te shërbimi, pastaj e ruan: të dhënat e gabuara nuk ruhen kurrë. */
    public void save(Settings s) {
        if (s.security().equals("none") && !inside(s.host())) throw ApiException.bad("Pa enkriptim lejohet vetëm një shërbim brenda rrjetit tuaj.");
        try {
            sender(s).testConnection();
        } catch (MessagingException e) {
            throw explain(e);
        }
        db.exec("""
                insert into mail_settings (id, host, port, security, username, password, sender) values (1, :h, :p, :s, :u, :w, :f)
                on conflict (id) do update set host = :h, port = :p, security = :s, username = :u, password = :w, sender = :f""",
                "h", s.host(), "p", s.port(), "s", s.security(), "u", s.username(), "w", s.password(), "f", s.sender());
    }

    public void send(String to, String subject, String text) { send(to, subject, text, null, null); }

    private void send(String to, String subject, String text, String file, byte[] pdf) {
        var s = settings().orElseThrow(() -> ApiException.conflict("Ky server nuk është lidhur ende me një shërbim email-i."));
        try {
            var sender = sender(s);
            var m = sender.createMimeMessage();
            var h = new MimeMessageHelper(m, pdf != null, "UTF-8");
            h.setFrom(s.sender(), "MarketetOS");
            h.setTo(to);
            h.setSubject(subject);
            h.setText(text + "\n\nMarketetOS");
            if (pdf != null) h.addAttachment(file, new org.springframework.core.io.ByteArrayResource(pdf), "application/pdf");
            sender.send(m);
        } catch (MailException | MessagingException | java.io.UnsupportedEncodingException e) {
            throw explain(e);
        }
    }

    /** Nga puna e një marketi: roli i marketit nuk e lexon dot fjalëkalimin e shërbimit, prandaj dërgohet jashtë transaksionit të tij, por përgjigjja pritet. */
    public void sendFile(String to, String subject, String text, String file, byte[] pdf) {
        var job = new java.util.concurrent.FutureTask<Void>(() -> { send(to, subject, text, file, pdf); return null; });
        Thread.startVirtualThread(job);
        try {
            job.get();
        } catch (java.util.concurrent.ExecutionException e) {
            throw e.getCause() instanceof ApiException a ? a : new IllegalStateException(e.getCause());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException(e);
        }
    }

    /** Pa pritur përgjigjen: koha e saj do të tregonte nëse llogaria ekziston, dhe një njoftim nuk duhet ta ndalë punën. */
    public void later(String to, String subject, String text) {
        if (to == null) return;
        Thread.startVirtualThread(() -> {
            try {
                if (ready()) send(to, subject, text);
            } catch (Exception e) {
                log.warn("Email-i nuk u dërgua: {}", e.getMessage());
            }
        });
    }

    private static JavaMailSenderImpl sender(Settings s) {
        var m = new JavaMailSenderImpl();
        m.setHost(s.host());
        m.setPort(s.port());
        m.setDefaultEncoding("UTF-8");
        if (!s.username().isEmpty()) {
            m.setUsername(s.username());
            m.setPassword(s.password());
        }
        var p = m.getJavaMailProperties();
        p.put("mail.smtp.auth", String.valueOf(!s.username().isEmpty()));
        p.put("mail.smtp.ssl.enable", String.valueOf(s.security().equals("tls")));
        p.put("mail.smtp.starttls.enable", String.valueOf(s.security().equals("starttls")));
        p.put("mail.smtp.starttls.required", String.valueOf(s.security().equals("starttls")));
        p.put("mail.smtp.ssl.checkserveridentity", "true");
        // Më e shkurtër se pritja e aplikacionit (12 sekonda), që ai të marrë arsyen e vërtetë.
        for (String k : List.of("connectiontimeout", "timeout", "writetimeout")) p.put("mail.smtp." + k, "5000");
        return m;
    }

    private static boolean inside(String host) {
        try {
            for (var a : InetAddress.getAllByName(host)) if (!a.isLoopbackAddress() && !a.isSiteLocalAddress()) return false;
            return true;
        } catch (java.net.UnknownHostException e) {
            return false;
        }
    }

    private static ApiException explain(Exception e) {
        log.warn("Shërbimi i email-it: {}", e.toString());
        for (Throwable t = e; t != null; t = t.getCause())
            if (t instanceof MailAuthenticationException || t instanceof AuthenticationFailedException) return ApiException.bad("Shërbimi i email-it nuk e pranoi përdoruesin ose fjalëkalimin.");
        String s = e.toString();
        return ApiException.bad(s.contains("connect") || s.contains("timed out") || s.contains("UnknownHost") ? "Shërbimi i email-it nuk u gjet. Kontrolloni serverin, portën dhe internetin."
                : s.contains("STARTTLS") || s.contains("SSL") || s.contains("TLS") ? "Lidhja e sigurt me shërbimin e email-it dështoi. Provoni mënyrën tjetër të sigurisë." : "Email-i nuk u dërgua. Kontrolloni adresën dhe të dhënat e shërbimit.");
    }
}
