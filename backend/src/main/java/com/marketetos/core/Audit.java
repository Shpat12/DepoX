package com.marketetos.core;

import org.springframework.stereotype.Component;

import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.UUID;

/** Historia e aktiviteteve. Shkruhet në të njëjtin transaksion me veprimin, pra s'ka veprim pa gjurmë. */
@Component
public class Audit {
    private static final DateTimeFormatter LATE = DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm");
    private final Db db;

    public Audit(Db db) { this.db = db; }

    public void log(String action, UUID storeId, UUID entityId, String summary) {
        CurrentUser u = Ctx.user();
        db.exec("insert into audit_log (store_id, user_id, user_name, action, entity_id, summary) values (:s, :u, :n, :a, :e, :t)",
                "s", storeId, "u", u.id(), "n", u.name(), "a", action, "e", entityId,
                "t", summary + Once.late().map(t -> " (pa internet, më " + LATE.format(t.atZone(ZoneId.of(u.timezone()))) + ")").orElse(""));
    }
}
