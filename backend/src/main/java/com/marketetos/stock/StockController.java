package com.marketetos.stock;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

@RestController
@RequestMapping("/api/stock")
@Transactional
public class StockController {
    private final Db db;
    private final Once once;
    private final StockService stock;
    private final Audit audit;

    public StockController(Db db, Once once, StockService stock, Audit audit) {
        this.db = db;
        this.once = once;
        this.stock = stock;
        this.audit = audit;
    }

    public record Adjust(@NotNull UUID storeId, @NotNull UUID productId, @NotNull @Pattern(regexp = "adjust|waste") String type,
                         @NotNull @Digits(integer = 9, fraction = 3) BigDecimal qty, @Size(max = 300) String note) {}
    public record Count(@NotNull UUID productId, @NotNull @DecimalMin("0") @Digits(integer = 9, fraction = 3) BigDecimal counted) {}
    public record Inventory(@NotNull UUID storeId, @NotEmpty @Size(max = 5000) List<@Valid Count> items, String note) {}
    public record Item(@NotNull UUID productId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty) {}
    public record Transfer(@NotNull UUID fromStoreId, @NotNull UUID toStoreId, @NotEmpty List<@Valid Item> items, String note) {}

    private Db.Row product(UUID id) { return db.one("select id, name, unit, cost_price from products where id = :id", "id", id); }

    @Access(Perm.STOCK)
    @PostMapping("/adjust")
    public Map<String, Object> adjust(@Valid @RequestBody Adjust in) {
        return once.run(() -> {
            Ctx.store(in.storeId());
            var p = product(in.productId());
            BigDecimal delta = in.type().equals("waste") ? in.qty().abs().negate() : in.qty();
            if (delta.signum() == 0) throw ApiException.bad("Sasia nuk mund të jetë zero.");
            // Arsyeja nuk është e detyrueshme: kush e bëri dhe kur shënohet gjithsesi.
            String note = in.note() == null || in.note().isBlank() ? null : in.note().trim();
            BigDecimal after = stock.move(in.storeId(), in.productId(), in.type(), delta, p.num("costPrice"), null, note);
            audit.log("stock." + in.type(), in.storeId(), in.productId(), (in.type().equals("waste") ? "Mall i dëmtuar/skaduar: " : "Korrigjim stoku: ")
                    + p.str("name") + " " + (delta.signum() > 0 ? "+" : "") + Money.qty(delta) + " " + p.str("unit") + " → " + Money.qty(after) + (note == null ? "" : " (" + note + ")"));
            return Map.of("qty", after);
        });
    }

    @Access(Perm.STOCK)
    @PostMapping("/inventory")
    public Map<String, Object> inventory(@Valid @RequestBody Inventory in) {
        return once.run(() -> {
            Ctx.store(in.storeId());
            UUID ref = UUID.randomUUID();
            int changed = 0;
            BigDecimal value = Money.ZERO;
            for (Count c : in.items().stream().sorted(Comparator.comparing(Count::productId)).toList()) {
                var p = product(c.productId());
                BigDecimal d = stock.set(in.storeId(), c.productId(), "inventory", c.counted(), p.num("costPrice"), ref, in.note());
                if (d.signum() == 0) continue;
                changed++;
                value = value.add(d.multiply(p.num("costPrice")));
            }
            audit.log("stock.inventory", in.storeId(), ref, "Inventar: " + in.items().size() + " produkte të numëruara, " + changed
                    + " me diferencë, vlera e diferencës " + Money.fmt(value));
            var out = new HashMap<String, Object>(Map.of("counted", in.items().size(), "changed", changed));
            if (Ctx.can(Perm.COSTS)) out.put("value", Money.round(value));
            return out;
        });
    }

    @Access(Perm.STOCK)
    @PostMapping("/transfer")
    public Map<String, Object> transfer(@Valid @RequestBody Transfer in) {
        return once.run(() -> {
            Ctx.store(in.fromStoreId());
            Ctx.store(in.toStoreId());
            if (in.fromStoreId().equals(in.toStoreId())) throw ApiException.bad("Zgjidhni dy pika të ndryshme.");
            UUID ref = UUID.randomUUID();
            // Rend i pandryshueshëm i kyçjes së rreshtave, që dy transfere të kundërta të mos bllokojnë njëra-tjetrën.
            List<UUID> order = new ArrayList<>(List.of(in.fromStoreId(), in.toStoreId()));
            Collections.sort(order);
            for (Item i : in.items().stream().sorted(Comparator.comparing(Item::productId)).toList()) {
                var p = product(i.productId());
                for (UUID s : order) {
                    boolean out = s.equals(in.fromStoreId());
                    BigDecimal after = stock.move(s, i.productId(), out ? "transfer_out" : "transfer_in", out ? i.qty().negate() : i.qty(), p.num("costPrice"), ref, in.note());
                    if (out && after.signum() < 0) throw ApiException.bad("Nuk ka mjaft stok për «" + p.str("name") + "».");
                }
            }
            audit.log("stock.transfer", in.fromStoreId(), ref, "Transfer " + in.items().size() + " produkte: "
                    + storeName(in.fromStoreId()) + " → " + storeName(in.toStoreId()));
            return Map.of("ok", true);
        });
    }

    private String storeName(UUID id) { return db.one("select name from stores where id = :id", "id", id).str("name"); }

    @Access(Perm.STOCK_VIEW)
    @GetMapping("/movements")
    public List<Db.Row> movements(@RequestParam UUID storeId, @RequestParam(required = false) UUID productId,
                                  @RequestParam(required = false) LocalDate from, @RequestParam(required = false) LocalDate to) {
        Range r = Range.of(from, to);
        return db.list("select m.id, m.created_at, m.type, m.qty, m.qty_after, m.note, p.name as product, p.unit, u.full_name as user_name"
                        + " from stock_movements m join products p on p.id = m.product_id join users u on u.id = m.user_id where m.store_id = :s"
                        + " and (:p::uuid is null or m.product_id = :p::uuid) and " + Range.on("m.created_at") + " order by m.id desc limit 1000",
                "s", Ctx.store(storeId), "p", productId, "from", r.from(), "to", r.to(), "tz", Range.tz());
    }

    /**
     * Skadencat: supozohet se malli shitet sipas radhës së pranimit (FIFO), prandaj stoku i mbetur
     * i takon pranimeve të fundit. Kështu punëtori nuk duhet të zgjedhë lotin gjatë shitjes.
     */
    public static final String EXPIRY_SQL = """
            select * from (
              select pi.product_id, p.name as product, p.unit, pu.store_id, st.name as store, pi.expiry_date,
                least(pi.qty, s.qty - coalesce(sum(pi.qty) over (partition by pu.store_id, pi.product_id
                  order by pu.created_at desc, pi.expiry_date desc nulls first, pi.id rows between unbounded preceding and 1 preceding), 0)) as qty
              from purchase_items pi join purchases pu on pu.id = pi.purchase_id
              join stock s on s.store_id = pu.store_id and s.product_id = pi.product_id
              join products p on p.id = pi.product_id join stores st on st.id = pu.store_id
              where pu.store_id = any(:stores) and s.qty > 0 and p.active
            ) x where qty > 0 and expiry_date is not null and expiry_date <= :until::date order by expiry_date, product limit 300""";

    @Access(Perm.STOCK_VIEW)
    @GetMapping("/expiring")
    public List<Db.Row> expiring(@RequestParam(required = false) UUID storeId, @RequestParam(defaultValue = "30") @Max(365) int days) {
        return db.list(EXPIRY_SQL, "stores", Ctx.stores(storeId), "until", Range.today().plusDays(days));
    }
}
