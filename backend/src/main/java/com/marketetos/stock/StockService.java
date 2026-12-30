package com.marketetos.stock;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDate;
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
        return move(store, product, type, delta, unitCost, ref, note, Once.at());
    }

    public BigDecimal move(UUID store, UUID product, String type, BigDecimal delta, BigDecimal unitCost, UUID ref, String note, Instant at) { return move(store, product, type, delta, unitCost, ref, note, at, null); }

    /** expiry: cila skadencë doli nga rafti, kur dihet (hiqet si e skaduar ose i kthehet distributorit). */
    public BigDecimal move(UUID store, UUID product, String type, BigDecimal delta, BigDecimal unitCost, UUID ref, String note, Instant at, LocalDate expiry) {
        BigDecimal after = db.one("""
                insert into stock (store_id, product_id, qty) values (:s, :p, :q)
                on conflict (store_id, product_id) do update set qty = stock.qty + excluded.qty returning qty""",
                "s", store, "p", product, "q", delta).num("qty");
        record(store, product, type, delta, after, unitCost, ref, note, at, expiry);
        // Veprim i vjetër që arrin pasi malli u numërua: numërimi e pa raftin pas tij, prandaj sasia nuk ndryshon përsëri.
        if (countedAfter(store, product, at)) {
            after = db.one("update stock set qty = qty - :q where store_id = :s and product_id = :p returning qty", "q", delta, "s", store, "p", product).num("qty");
            record(store, product, "inventory", delta.negate(), after, unitCost, ref, "Numërimi i mëvonshëm e përfshinte tashmë", at, null);
        }
        return after;
    }

    private boolean countedAfter(UUID store, UUID product, Instant at) {
        return at.isBefore(Instant.now().minusSeconds(2)) && db.find("select 1 as x from stock_movements where store_id = :s and product_id = :p and type = 'inventory' and created_at > :at limit 1", "s", store, "p", product, "at", at).isPresent();
    }

    /** Vendos sasinë e numëruar dhe kthen diferencën ndaj sasisë së mëparshme. */
    public BigDecimal set(UUID store, UUID product, String type, BigDecimal counted, BigDecimal unitCost, UUID ref, String note) {
        db.exec("insert into stock (store_id, product_id, qty) values (:s, :p, 0) on conflict do nothing", "s", store, "p", product);
        BigDecimal before = db.one("select qty from stock where store_id = :s and product_id = :p for no key update", "s", store, "p", product).num("qty");
        // Një numërim më i ri ka mbërritur para këtij: vlen ai.
        if (Once.late().isPresent() && countedAfter(store, product, Once.at())) return BigDecimal.ZERO;
        // Numërim pa internet: ajo që ka lëvizur pas numërimit nuk është gabim i numërimit.
        BigDecimal moved = Once.late().map(t -> db.one("select coalesce(sum(qty), 0) as q from stock_movements where store_id = :s and product_id = :p and created_at > :t", "s", store, "p", product, "t", t).num("q")).orElse(BigDecimal.ZERO);
        BigDecimal now = counted.add(moved), delta = now.subtract(before);
        // Edhe numërimi pa diferencë shënohet: ai tregon se çka u shit më parë është përfshirë.
        if (delta.signum() == 0 && !type.equals("inventory")) return delta;
        db.exec("update stock set qty = :q where store_id = :s and product_id = :p", "q", now, "s", store, "p", product);
        record(store, product, type, delta, now, unitCost, ref, note, Once.at(), null);
        return delta;
    }

    private void record(UUID store, UUID product, String type, BigDecimal delta, BigDecimal after, BigDecimal cost, UUID ref, String note, Instant at, LocalDate expiry) {
        db.exec("""
                insert into stock_movements (store_id, product_id, type, qty, qty_after, unit_cost, ref_id, note, user_id, created_at, expiry_date)
                values (:s, :p, :t, :q, :a, :c, :r, :n, :u, :at, :e)""", "s", store, "p", product, "t", type, "q", delta, "a", after,
                "c", Money.nz(cost), "r", ref, "n", note, "u", Ctx.user().id(), "at", at, "e", expiry);
    }
}
