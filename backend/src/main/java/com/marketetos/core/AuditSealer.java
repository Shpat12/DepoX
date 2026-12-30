package com.marketetos.core;

import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.*;

/**
 * Zinxhiri i historisë: çdo rresht merr një numër dhe një shenjë të llogaritur nga i mëparshmi, prandaj një rresht i ndryshuar,
 * i hequr ose i futur më vonë e prish zinxhirin. Mbyllet veçmas, që shitjet e arkave të mos presin njëra-tjetrën.
 */
@Component
public class AuditSealer {
    private static final String FIELDS = "id, business_id, store_id, user_id, user_name, action, entity_id, summary, created_at, seal, seal_no";
    private static final int BATCH = 1000;
    private final Db db;
    private final LogKey key;
    private final TransactionTemplate tx;

    public AuditSealer(Db db, LogKey key, PlatformTransactionManager tm) {
        this.db = db;
        this.key = key;
        this.tx = new TransactionTemplate(tm);
    }

    @Scheduled(fixedDelay = 5_000, initialDelay = 5_000)
    public void seal() {
        if (!key.ready()) return;
        for (var b : db.list("select distinct business_id from audit_log where seal is null"))
            while (Objects.requireNonNull(tx.execute(t -> batch(b.id("businessId")))) == BATCH) ;
    }

    private int batch(UUID business) {
        db.exec("insert into audit_heads (business_id) values (:b) on conflict do nothing", "b", business);
        var head = db.one("select no, seal from audit_heads where business_id = :b for no key update", "b", business);
        long no = head.lng("no");
        String last = head.str("seal");
        var rows = db.list("select " + FIELDS + " from audit_log where business_id = :b and seal is null order by id limit " + BATCH, "b", business);
        for (var r : rows) {
            last = key.seal(text(last, ++no, r));
            db.exec("update audit_log set seal = :s, seal_no = :n, summary = :t where id = :id", "s", last, "n", no, "t", key.close(r.str("summary")), "id", r.get("id"));
        }
        db.exec("update audit_heads set no = :n, seal = :s where business_id = :b", "n", no, "s", last, "b", business);
        return rows.size();
    }

    private String text(String before, long no, Db.Row r) {
        return String.join("\u001f", before, "" + no, "" + r.get("businessId"), "" + r.get("storeId"), "" + r.get("userId"), r.str("userName"), r.str("action"), "" + r.get("entityId"), "" + r.time("createdAt"), key.open(r.str("summary")));
    }

    /** Kalon tërë zinxhirin e marketit të kyçur. [broken]: rreshti i parë që nuk përputhet. */
    public Map<String, Object> check(UUID business) {
        var out = new LinkedHashMap<String, Object>();
        out.put("protected", key.ready());
        var head = db.find("select no, seal from audit_heads where business_id = :b", "b", business);
        long no = 0;
        String last = "";
        while (true) {
            var rows = db.list("select " + FIELDS + " from audit_log where business_id = :b and seal_no > :n order by seal_no limit " + BATCH, "b", business, "n", no);
            for (var r : rows) {
                if (r.lng("sealNo") != no + 1 || !key.matches(r.str("seal"), text(last, no + 1, r))) {
                    out.put("broken", Map.of("no", no + 1, "at", r.time("createdAt")));
                    out.put("checked", no);
                    return out;
                }
                no++;
                last = r.str("seal");
            }
            if (rows.size() < BATCH) break;
        }
        out.put("checked", no);
        // Rreshtat e fundit të fshirë nuk lënë vrimë: i tregon koka e zinxhirit.
        if (head.isPresent() && (head.get().lng("no") != no || !head.get().str("seal").equals(last))) out.put("broken", Map.of("no", no + 1));
        return out;
    }
}
