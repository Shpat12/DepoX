package com.marketetos.stock;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.UUID;

/** E vetmja rrugë për ta ndryshuar stokun: çdo ndryshim shkruhet edhe në librin e lëvizjeve. */
@Service
public class StockService {
    private final Db db;

    public StockService(Db db) { this.db = db; }

    /**
     * Stoku lejohet të bjerë nën zero: një shitje e kryer (sidomos pa internet) është fakt dhe nuk refuzohet;
     * minusi tregon se diku mungon një pranim malli ose duhet inventar.
     */
    public BigDecimal move(UUID store, UUID product, String type, BigDecimal delta, BigDecimal unitCost, UUID ref, String note) {
        BigDecimal after = db.one("""
                insert into stock (store_id, product_id, qty) values (:s, :p, :q)
                on conflict (store_id, product_id) do update set qty = stock.qty + excluded.qty returning qty""",
                "s", store, "p", product, "q", delta).num("qty");
        record(store, product, type, delta, after, unitCost, ref, note);
        return after;
    }

    /** Vendos sasinë e numëruar dhe kthen diferencën ndaj sasisë së mëparshme. */
    public BigDecimal set(UUID store, UUID product, String type, BigDecimal counted, BigDecimal unitCost, UUID ref, String note) {
        db.exec("insert into stock (store_id, product_id, qty) values (:s, :p, 0) on conflict do nothing", "s", store, "p", product);
        BigDecimal before = db.one("select qty from stock where store_id = :s and product_id = :p for update", "s", store, "p", product).num("qty");
        BigDecimal delta = counted.subtract(before);
        if (delta.signum() == 0) return delta;
        db.exec("update stock set qty = :q where store_id = :s and product_id = :p", "q", counted, "s", store, "p", product);
        record(store, product, type, delta, counted, unitCost, ref, note);
        return delta;
    }

    private void record(UUID store, UUID product, String type, BigDecimal delta, BigDecimal after, BigDecimal cost, UUID ref, String note) {
        db.exec("""
                insert into stock_movements (store_id, product_id, type, qty, qty_after, unit_cost, ref_id, note, user_id)
                values (:s, :p, :t, :q, :a, :c, :r, :n, :u)""", "s", store, "p", product, "t", type, "q", delta, "a", after,
                "c", Money.nz(cost), "r", ref, "n", note, "u", Ctx.user().id());
    }
}
