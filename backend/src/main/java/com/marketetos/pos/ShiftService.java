package com.marketetos.pos;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.*;

@Service
public class ShiftService {
    private final Db db;
    private final Audit audit;

    public ShiftService(Db db, Audit audit) {
        this.db = db;
        this.audit = audit;
    }

    /** Hapja është idempotente: e njëjta id mund të dërgohet dy herë pa pasoja. */
    public UUID open(UUID id, UUID registerId, BigDecimal openingFloat, Instant at, String note) {
        var reg = db.one("select id, name, store_id from registers where id = :r and active for no key update", "r", registerId);
        UUID store = Ctx.store(reg.id("storeId"));
        if (db.find("select id from shifts where id = :id", "id", id).isPresent()) return id;
        if (db.find("select id from shifts where register_id = :r and closed_at is null", "r", registerId).isPresent())
            throw ApiException.conflict("Kjo arkë është tashmë e hapur.");
        db.exec("insert into shifts (id, store_id, register_id, opened_by, opened_at, opening_float, note) values (:id, :s, :r, :u, :a, :f, :n)",
                "id", id, "s", store, "r", registerId, "u", Ctx.user().id(), "a", at, "f", openingFloat, "n", note);
        audit.log("shift.open", store, id, "Hapi arkën «" + reg.str("name") + "» me " + Money.fmt(openingFloat));
        return id;
    }

    /** Turni i hapur i një arke, i kyçur që mbyllja të mos ndodhë në mes të veprimit. */
    public UUID requireOpen(UUID registerId) {
        if (registerId == null) throw ApiException.bad("Zgjidhni arkën.");
        var s = db.find("select id, store_id from shifts where register_id = :r and closed_at is null for no key update", "r", registerId)
                .orElseThrow(() -> ApiException.conflict("Hapni arkën para këtij veprimi."));
        Ctx.store(s.id("storeId"));
        return s.id("id");
    }

    public void cash(UUID shift, String type, BigDecimal amount, String note, UUID ref) {
        db.exec("insert into cash_movements (shift_id, type, amount, note, ref_id, user_id, created_at) values (:s, :t, :a, :n, :r, :u, :at)",
                "s", shift, "t", type, "a", amount, "n", note, "r", ref, "u", Ctx.user().id(), "at", Once.at());
    }

    /** Paratë që duhet të jenë fizikisht në sirtar: fillimi + shitjet cash ± lëvizjet. */
    public BigDecimal expected(UUID shift) {
        return db.one("""
                select s.opening_float
                  + coalesce((select sum(p.amount) from sale_payments p join sales x on x.id = p.sale_id
                              where x.shift_id = s.id and x.status = 'completed' and p.method = 'cash'), 0)
                  + coalesce((select sum(m.amount) from cash_movements m where m.shift_id = s.id), 0) as expected
                from shifts s where s.id = :s""", "s", shift).num("expected");
    }
}
