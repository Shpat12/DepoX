package com.marketetos.core;

import org.springframework.stereotype.Component;

import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.UUID;

/** Historia e aktiviteteve. Shkruhet në të njëjtin transaksion me veprimin, pra s'ka veprim pa gjurmë. Zinxhirin e mbyll AuditSealer. */
@Component
public class Audit {
    private static final DateTimeFormatter LATE = DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm");
    private final Db db;
    private final LogKey key;

    public Audit(Db db, LogKey key) {
        this.db = db;
        this.key = key;
    }

    public void log(String action, UUID storeId, UUID entityId, String summary) {
        CurrentUser u = Ctx.user();
        db.exec("insert into audit_log (store_id, user_id, user_name, action, entity_id, summary) values (:s, :u, :n, :a, :e, :t)",
                "s", storeId, "u", u.id(), "n", u.name(), "a", action, "e", entityId,
                "t", key.close(summary + Once.late().map(t -> " (pa internet, më " + LATE.format(t.atZone(ZoneId.of(u.timezone()))) + ")").orElse("")));
    }

    /** Kur askush nuk është ende i kyçur në këtë market: hyrja, rivendosja e fjalëkalimit, Super Admin-i. */
    public void log(UUID business, UUID user, String name, String action, UUID entityId, String summary) {
        db.exec("insert into audit_log (business_id, user_id, user_name, action, entity_id, summary) values (:b, :u, :n, :a, :e, :t)", "b", business, "u", user, "n", name, "a", action, "e", entityId, "t", key.close(summary));
    }

    public List<Db.Row> open(List<Db.Row> rows) {
        rows.forEach(r -> r.computeIfPresent("summary", (k, v) -> key.open((String) v)));
        return rows;
    }
}
