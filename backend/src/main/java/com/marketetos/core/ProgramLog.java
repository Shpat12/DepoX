package com.marketetos.core;

import org.slf4j.*;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.boot.system.ApplicationHome;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.io.*;
import java.nio.file.Files;
import java.security.*;
import java.util.*;

/**
 * Gjurmët e ndryshimeve në vetë programin (ATK, KT 26.6): kur serveri niset me version tjetër, ose me skedar tjetër nën të njëjtin
 * version, shënohet te historia e çdo marketi. Versionet e aplikacioneve i shënon DeviceController.
 */
@Component
public class ProgramLog {
    private static final Logger log = LoggerFactory.getLogger(ProgramLog.class);
    private static final UUID NOBODY = new UUID(0, 0);
    private final Db db;
    private final LogKey key;
    private final AppProps props;
    private final TransactionTemplate tx;

    public ProgramLog(Db db, LogKey key, AppProps props, PlatformTransactionManager tm) {
        this.db = db;
        this.key = key;
        this.props = props;
        this.tx = new TransactionTemplate(tm);
    }

    /** Leximi i skedarit zgjat pak: serveri nuk e pret. */
    @EventListener(ApplicationReadyEvent.class)
    public void started() {
        Thread.ofVirtual().start(() -> {
            try {
                File jar = new ApplicationHome(getClass()).getSource();
                started(props.version(), jar != null && jar.isFile() ? fingerprint(jar) : "zhvillim");
            } catch (Exception e) {
                log.warn("Versioni i programit nuk u shënua te historia: {}", e.toString());
            }
        });
    }

    public void started(String version, String print) {
        tx.executeWithoutResult(t -> {
            var last = db.find("select version, fingerprint from program_log order by id desc limit 1");
            String before = last.map(r -> r.str("version")).orElse(null);
            if (version.equals(before) && print.equals(last.get().str("fingerprint"))) return;
            db.exec("insert into program_log (version, fingerprint) values (:v, :f)", "v", version, "f", print);
            String text = before == null ? "Programi i serverit: versioni " + version + ", shenja " + print
                    : version.equals(before) ? "Programi i serverit u ndryshua pa ndryshuar versionin (" + version + "): shenja " + last.get().str("fingerprint") + " → " + print
                    : "Programi i serverit: versioni " + before + " → " + version + ", shenja " + print;
            db.exec("insert into audit_log (business_id, user_id, user_name, action, summary) select id, :u, 'MarketetOS', 'system.server', :t from businesses", "u", NOBODY, "t", key.close(text));
        });
    }

    private static String fingerprint(File jar) throws IOException, NoSuchAlgorithmException {
        var d = MessageDigest.getInstance("SHA-256");
        try (InputStream in = Files.newInputStream(jar.toPath())) {
            byte[] b = new byte[1 << 16];
            for (int n; (n = in.read(b)) > 0; ) d.update(b, 0, n);
        }
        return HexFormat.of().formatHex(d.digest(), 0, 8);
    }
}
