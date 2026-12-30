package com.marketetos.supply;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.UUID;

/** Borxhi te distributorët ulet vetëm këtu: me pagesë ose me mall të kthyer. */
@Service
public class SupplierDebt {
    private final Db db;

    public SupplierDebt(Db db) { this.db = db; }

    /** Mbulon faturën e zgjedhur, ose faturat më të vjetra me radhë. Kthen pjesën që nuk pati çka të mbulojë. */
    public BigDecimal cover(UUID supplier, UUID purchase, BigDecimal amount) {
        BigDecimal left = amount;
        for (var p : db.list("""
                select id, total - paid as due from purchases where supplier_id = :s and paid < total and store_id = any(:st) and (:p::uuid is null or id = :p::uuid)
                order by coalesce(due_date, invoice_date), number for no key update""", "s", supplier, "p", purchase, "st", Ctx.stores(null))) {
            if (left.signum() == 0) break;
            BigDecimal part = left.min(p.num("due"));
            db.exec("update purchases set paid = paid + :a where id = :id", "a", part, "id", p.id("id"));
            left = left.subtract(part);
        }
        return left;
    }
}
