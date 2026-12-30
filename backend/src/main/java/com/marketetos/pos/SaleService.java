package com.marketetos.pos;

import com.marketetos.core.*;
import com.marketetos.fiscal.FiscalService;
import com.marketetos.invoices.InvoiceService;
import com.marketetos.stock.StockService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDate;
import java.util.*;

@Service
public class SaleService {
    private final Db db;
    private final Audit audit;
    private final StockService stock;
    private final ShiftService shifts;
    private final FiscalService fiscal;
    private final InvoiceService invoices;

    public SaleService(Db db, Audit audit, StockService stock, ShiftService shifts, FiscalService fiscal, InvoiceService invoices) {
        this.db = db;
        this.audit = audit;
        this.stock = stock;
        this.shifts = shifts;
        this.fiscal = fiscal;
        this.invoices = invoices;
    }

    public record Item(@NotNull UUID productId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty,
                       @NotNull @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal unitPrice,
                       @DecimalMin("0") @Digits(integer = 8, fraction = 2) BigDecimal discount) {}
    public record Pay(@NotNull @Pattern(regexp = "cash|card|credit") String method, @NotNull @Positive @Digits(integer = 8, fraction = 2) BigDecimal amount) {}
    /** paperNo = kupon nga blloku i letrës, i shkruar me dorë kur pajisja ishte e prishur. offline = shitja ka ndodhur pa internet dhe po dërgohet më vonë; soldBy = arkëtari që e ka kryer.
     *  doc: «invoice» faturë tatimore për këtë shitje, «monthly» hyn te fatura e muajit; atëherë nuk ka kupon fiskal. proformaId = profatura nga e cila u bë. */
    public record Sale(@NotNull UUID id, @NotNull UUID registerId, @NotNull UUID shiftId, UUID customerId, UUID soldBy, Instant soldAt, boolean offline,
                       @NotEmpty @Size(max = 500) List<@Valid Item> items, @NotNull @Size(max = 3) List<@Valid Pay> payments,
                       @Digits(integer = 8, fraction = 2) BigDecimal tendered, @Valid FiscalService.Coupon fiscal, @Pattern(regexp = "[0-9A-Za-z/-]{1,20}", message = "vetëm shifra dhe shkronja") String paperNo,
                       @Pattern(regexp = "invoice|monthly") String doc, LocalDate dueDate, UUID proformaId) {}
    public record ReturnItem(@NotNull UUID saleItemId, @NotNull @Positive @Digits(integer = 9, fraction = 3) BigDecimal qty) {}
    public record Return(@NotNull UUID id, UUID registerId, @NotBlank(message = "shkruani arsyen") String reason,
                         @NotNull @Pattern(regexp = "cash|card|credit") String method, boolean restock, @NotEmpty List<@Valid ReturnItem> items, @Valid FiscalService.Coupon fiscal) {}

    public Map<String, Object> sell(Sale in) { return sell(in, Money.ZERO); }

    /** prepaid: pjesa e borxhit që ka ardhur tashmë në bankë, sipas profaturës; malli merret më vonë. */
    public Map<String, Object> sell(Sale in, BigDecimal prepaid) {
        var reg = db.one("select id, store_id from registers where id = :r", "r", in.registerId());
        UUID store = Ctx.store(reg.id("storeId"));
        var known = existing(in.id());
        if (known != null) return known;

        boolean paper = in.paperNo() != null;
        if (paper) {
            Ctx.require(Perm.SALES_VOID);
            if (!in.offline() || in.soldAt() == null || in.soldAt().isAfter(Instant.now())) throw ApiException.bad("Shkruani datën dhe orën e kuponit nga blloku.");
            if (db.find("select id from sales where paper_no = :p", "p", in.paperNo()).isPresent()) throw ApiException.conflict("Kuponi nr. " + in.paperNo() + " i bllokut është regjistruar më parë.");
        }
        CurrentUser me = Ctx.user();
        UUID seller = in.offline() && in.soldBy() != null ? in.soldBy() : me.id();
        if (!seller.equals(me.id()) && db.find("select id from users where id = :u", "u", seller).isEmpty()) throw ApiException.bad("Arkëtari nuk u gjet.");
        Instant now = Instant.now();
        Instant soldAt = in.offline() && in.soldAt() != null && in.soldAt().isBefore(now) ? in.soldAt() : now;

        UUID shift = resolveShift(in, store, soldAt);
        // Kyçja e turnit i rendit shitjet e së njëjtës arkë; kontrollo përsëri nëse kjo shitje mbërriti ndërkohë.
        known = existing(in.id());
        if (known != null) return known;

        var business = db.one("select vat_registered, stock_policy from businesses");
        boolean vatRegistered = business.bool("vatRegistered"), strict = !in.offline() && prepaid.signum() == 0 && "block".equals(business.str("stockPolicy"));
        record Line(Item in, Db.Row p, BigDecimal discount, BigDecimal total, BigDecimal vatRate, BigDecimal vat) {}
        // TVSH-ja rrumbullakohet për secilën normë të kuponit; rreshtat e ndajnë mes vete pa mbetje.
        var byRate = new TreeMap<BigDecimal, BigDecimal>();
        List<Line> lines = new ArrayList<>();
        BigDecimal subtotal = Money.ZERO, discount = Money.ZERO, total = Money.ZERO, vat = Money.ZERO;
        List<String> priceChanges = new ArrayList<>();
        for (Item i : in.items()) {
            var p = db.one("select id, name, unit, sale_price, cost_price, vat_rate, active from products where id = :id", "id", i.productId());
            if (!in.offline() && !p.bool("active")) throw ApiException.conflict("Produkti «" + p.str("name") + "» është fshirë.");
            BigDecimal gross = Money.round(i.unitPrice().multiply(i.qty()));
            BigDecimal d = Money.nz(i.discount());
            if (d.compareTo(gross) > 0) throw ApiException.bad("Zbritja e «" + p.str("name") + "» është më e madhe se çmimi.");
            if (d.signum() > 0 && !in.offline() && prepaid.signum() == 0) Ctx.require(Perm.DISCOUNT);
            if (i.unitPrice().compareTo(p.num("salePrice")) != 0) {
                // Pa internet, arka mund të ketë pasur çmim të vjetër: shitja ka ndodhur, prandaj pranohet dhe evidentohet.
                if (!in.offline() && prepaid.signum() == 0 && !Ctx.can(Perm.DISCOUNT))
                    throw new ApiException(409, "price_changed", "Çmimi i «" + p.str("name") + "» ka ndryshuar në " + Money.fmt(p.num("salePrice")) + ".");
                priceChanges.add(p.str("name") + " " + Money.fmt(p.num("salePrice")) + " → " + Money.fmt(i.unitPrice()));
            }
            BigDecimal rate = vatRegistered ? p.num("vatRate") : BigDecimal.ZERO;
            BigDecimal t = gross.subtract(d);
            BigDecimal before = byRate.getOrDefault(rate, Money.ZERO), v = Money.vatOf(before.add(t), rate).subtract(Money.vatOf(before, rate));
            byRate.put(rate, before.add(t));
            lines.add(new Line(i, p, d, t, rate, v));
            subtotal = subtotal.add(gross);
            discount = discount.add(d);
            total = total.add(t);
            vat = vat.add(v);
        }

        BigDecimal paid = in.payments().stream().map(Pay::amount).reduce(Money.ZERO, BigDecimal::add);
        if (paid.compareTo(total) != 0) throw ApiException.bad("Pagesat (" + Money.fmt(paid) + ") nuk përputhen me totalin (" + Money.fmt(total) + ").");
        BigDecimal cash = in.payments().stream().filter(p -> p.method().equals("cash")).map(Pay::amount).reduce(Money.ZERO, BigDecimal::add);
        // Faturën tatimore e merr biznesi në vend të kuponit fiskal.
        if (in.doc() == null) fiscal.required(in.fiscal(), total, in.offline() && !paper);
        else checkDoc(in, total, cash);
        BigDecimal credit = in.payments().stream().filter(p -> p.method().equals("credit")).map(Pay::amount).reduce(Money.ZERO, BigDecimal::add);
        if (credit.signum() > 0) checkCredit(in, credit, prepaid);

        long number = db.one("update stores set last_sale_no = last_sale_no + 1 where id = :s returning last_sale_no", "s", store).lng("lastSaleNo");
        db.exec("""
                insert into sales (id, store_id, register_id, shift_id, user_id, customer_id, number, sold_at, offline, subtotal, discount, total, vat_total, tendered, paper_no, doc, delivery_no, due_date, goods_waiting)
                values (:id, :s, :r, :sh, :u, :c, :n, :at, :o, :sub, :d, :t, :v, :te, :pn, :doc, :dn, :due, :gw)""",
                "id", in.id(), "s", store, "r", in.registerId(), "sh", shift, "u", seller, "c", in.customerId(), "n", number, "at", soldAt,
                "o", in.offline(), "sub", subtotal, "d", discount, "t", total, "v", vat, "te", in.tendered(), "pn", in.paperNo(), "doc", in.doc(), "dn", "monthly".equals(in.doc()) ? invoices.deliveryNo() : null,
                "due", "invoice".equals(in.doc()) && credit.signum() > 0 ? invoices.due(in.customerId(), in.offline() ? null : in.dueDate(), Range.day(soldAt)) : null, "gw", prepaid.signum() > 0);
        for (Line l : lines)
            db.exec("""
                    insert into sale_items (sale_id, product_id, name, unit, qty, unit_price, discount, total, vat_rate, unit_cost, vat, cost)
                    values (:s, :p, :n, :un, :q, :up, :d, :t, :v, :c, :vat, :cost)""", "s", in.id(), "p", l.p().id("id"), "n", l.p().str("name"), "un", l.p().str("unit"),
                    "q", l.in().qty(), "up", l.in().unitPrice(), "d", l.discount(), "t", l.total(), "v", l.vatRate(), "c", l.p().num("costPrice"),
                    "vat", l.vat(), "cost", Money.costOf(l.in().qty(), l.p().num("costPrice"), l.vatRate()));
        for (Pay p : in.payments())
            db.exec("insert into sale_payments (sale_id, method, amount) values (:s, :m, :a)", "s", in.id(), "m", p.method(), "a", p.amount());
        if (credit.signum() > 0) ledger(in.customerId(), "sale", credit, in.id(), "Shitja #" + number, soldAt);
        // Rend i pandryshueshëm i produkteve = pa bllokime mes arkave që shesin të njëjtat artikuj.
        lines.stream().sorted(Comparator.comparing(l -> l.p().id("id")))
                .forEach(l -> {
                    BigDecimal after = stock.move(store, l.p().id("id"), "sale", l.in().qty().negate(), l.p().num("costPrice"), in.id(), null, soldAt);
                    // Shitja pa internet ka ndodhur tashmë, prandaj nuk ndalohet kurrë.
                    if (strict && after.signum() < 0) throw new ApiException(409, "no_stock", "Nuk ka mjaft stok për «" + l.p().str("name") + "»: mungojnë " + Money.qty(after.negate()) + " " + l.p().str("unit") + ".");
                });

        if (discount.signum() > 0) audit.log("sale.discount", store, in.id(), "Zbritje " + Money.fmt(discount) + " në shitjen #" + number);
        if (!priceChanges.isEmpty()) audit.log("sale.price_override", store, in.id(), "Çmim tjetër nga katalogu në shitjen #" + number + ": " + String.join(", ", priceChanges));
        fiscal.keep(in.fiscal(), FiscalService.SALE, store, in.id(), null, total, in.offline());
        if (paper) audit.log("sale.paper", store, in.id(), "Shitja #" + number + " (" + Money.fmt(total) + ") u regjistrua nga kuponi nr. " + in.paperNo() + " i bllokut të letrës");
        else if (in.offline()) afterLateSale(shift, store, in.id(), number, seller.equals(me.id()));
        if (in.proformaId() != null) useProforma(in);
        if ("invoice".equals(in.doc())) invoices.afterSale(in.id(), in.customerId());
        var out = new LinkedHashMap<String, Object>(Map.of("id", in.id(), "number", number, "total", total, "duplicate", false));
        if (in.doc() != null) out.putAll(invoices.of(in.id()));
        return out;
    }

    /** Fatura nuk premtohet kur nuk mund të lëshohet. Shitja që ka ndodhur pa internet ruhet gjithmonë, dhe shihet te «Presin faturën». */
    private void checkDoc(Sale in, BigDecimal total, BigDecimal cash) {
        if (in.fiscal() != null || in.paperNo() != null) throw ApiException.bad("Shitja me faturë tatimore nuk ka kupon fiskal.");
        if (in.customerId() == null) throw ApiException.bad("Zgjidhni biznesin për faturën.");
        if (in.offline()) return;
        if (total.signum() == 0) throw ApiException.bad("Fatura nuk lëshohet për 0,00 €.");
        if (cash.signum() > 0 && total.compareTo(InvoiceService.CASH_LIMIT) > 0) throw ApiException.conflict("Mbi 300 € bizneset paguajnë vetëm me bankë ose kartelë (ligji 08/L-257, neni 6.9).");
        if ("monthly".equals(in.doc()) && in.payments().stream().anyMatch(p -> !p.method().equals("credit"))) throw ApiException.bad("Te fatura e muajit pagesa bëhet më vonë. Për pagesë tani zgjidhni «Faturë».");
        invoices.problem(in.customerId()).ifPresent(m -> { throw ApiException.conflict(m); });
    }

    private void useProforma(Sale in) {
        var p = db.one("select number, customer_id, sale_id, cancelled_at from proformas where id = :p for no key update", "p", in.proformaId());
        if (!in.offline() && (p.get("saleId") != null || p.get("cancelledAt") != null)) throw ApiException.conflict("Profatura " + p.str("number") + " është përdorur ose anuluar.");
        if (!p.id("customerId").equals(in.customerId())) throw ApiException.bad("Profatura " + p.str("number") + " i takon një biznesi tjetër.");
        db.exec("update proformas set sale_id = :s where id = :p and sale_id is null", "s", in.id(), "p", in.proformaId());
    }

    private Map<String, Object> existing(UUID id) {
        return db.find("select id, number, total from sales where id = :id", "id", id)
                .map(s -> {
                    Map<String, Object> out = new LinkedHashMap<>(Map.of("id", id, "number", s.get("number"), "total", s.get("total"), "duplicate", true));
                    out.putAll(invoices.of(id));
                    return out;
                }).orElse(null);
    }

    /**
     * Një shitje pa internet nuk humbet kurrë për shkak të turnit: nëse turni i vet nuk ekziston (p.sh. u hap pa internet
     * ndërsa arka ishte tashmë e hapur), shkon te turni i hapur i arkës; nëse as ai nuk ekziston, hapet një i ri.
     */
    private UUID resolveShift(Sale in, UUID store, Instant soldAt) {
        var s = db.find("select id, register_id, closed_at from shifts where id = :id for no key update", "id", in.shiftId());
        if (s.isPresent() && s.get().id("registerId").equals(in.registerId()) && (s.get().get("closedAt") == null || in.offline())) return in.shiftId();
        if (!in.offline()) throw ApiException.conflict("Arka është e mbyllur. Hapeni para se të shisni.");
        var open = db.find("select id from shifts where register_id = :r and closed_at is null for no key update", "r", in.registerId());
        if (open.isPresent()) return open.get().id("id");
        return shifts.open(s.isPresent() ? UUID.randomUUID() : in.shiftId(), in.registerId(), Money.ZERO, soldAt, "Hapur automatikisht gjatë sinkronizimit");
    }

    private void checkCredit(Sale in, BigDecimal credit, BigDecimal prepaid) {
        if (credit.compareTo(prepaid) > 0) Ctx.require(Perm.CREDIT);
        if (in.customerId() == null) throw ApiException.bad("Zgjidhni klientin për shitjen me borxh.");
        var c = db.one("select name, credit_limit, active from customers where id = :c for no key update", "c", in.customerId());
        if (in.offline()) {
            if (!c.bool("active")) back(in.customerId(), c.str("name"));
            return;
        }
        if (!c.bool("active")) throw ApiException.bad("Ky klient është çaktivizuar.");
        if (c.num("creditLimit") != null && balance(in.customerId()).add(credit).subtract(prepaid).compareTo(c.num("creditLimit")) > 0)
            throw ApiException.conflict("«" + c.str("name") + "» e kalon limitin e borxhit prej " + Money.fmt(c.num("creditLimit")) + ".");
    }

    /** U fshi derisa arka punonte pa internet: borxhi ka ndodhur, prandaj klienti kthehet në listë që të shihet. NUI-n mund ta ketë marrë ndërkohë një biznes tjetër. */
    private void back(UUID customer, String name) {
        db.exec("update customers c set active = true, tax_number = case when exists (select from customers x where x.active and x.company and x.tax_number = c.tax_number) then null else c.tax_number end where id = :c", "c", customer);
        audit.log("customer.back", null, customer, "Klienti «" + name + "» u kthye në listë: iu shit me borxh pa internet pasi ishte fshirë");
    }

    private void afterLateSale(UUID shift, UUID store, UUID sale, long number, boolean sameUser) {
        String extra = sameUser ? "" : ", dërguar nga një përdorues tjetër";
        if (db.exec("update shifts set expected_cash = :e where id = :s and closed_at is not null", "e", shifts.expected(shift), "s", shift) > 0)
            extra += "; turni ishte mbyllur, shuma e pritur u rillogarit";
        audit.log("sale.offline", store, sale, "Shitja #" + number + " u sinkronizua pas punës pa internet" + extra);
    }

    public BigDecimal balance(UUID customer) {
        return db.one("select coalesce(sum(amount), 0) as b from customer_ledger where customer_id = :c", "c", customer).num("b");
    }

    public void ledger(UUID customer, String type, BigDecimal amount, UUID ref, String note) { ledger(customer, type, amount, ref, note, Once.at()); }

    private void ledger(UUID customer, String type, BigDecimal amount, UUID ref, String note, Instant at) {
        db.exec("insert into customer_ledger (customer_id, type, amount, ref_id, note, user_id, created_at) values (:c, :t, :a, :r, :n, :u, :at)",
                "c", customer, "t", type, "a", amount, "r", ref, "n", note, "u", Ctx.user().id(), "at", at);
    }

    private Db.Row lockSale(UUID id) {
        // Turni kyçet i pari, me të njëjtin rend si te shitja dhe mbyllja.
        var s = db.one("select shift_id, store_id from sales where id = :id", "id", id);
        Ctx.store(s.id("storeId"));
        db.one("select id from shifts where id = :s for no key update", "s", s.id("shiftId"));
        return db.one("select s.*, sh.closed_at as shift_closed_at from sales s join shifts sh on sh.id = s.shift_id where s.id = :id for no key update of s", "id", id);
    }

    /** Anulimi lejohet vetëm derisa turni është i hapur; më vonë paratë dalin nga arka e sotme, pra bëhet kthim. */
    public void voidSale(UUID id, String reason, FiscalService.Coupon coupon) {
        var s = lockSale(id);
        if (s.str("status").equals("voided")) throw ApiException.conflict("Shitja është anuluar tashmë.");
        if (s.get("shiftClosedAt") != null) throw ApiException.conflict("Arka e kësaj shitjeje është mbyllur. Përdorni «Kthim».");
        if (db.find("select id from returns where sale_id = :id", "id", id).isPresent()) throw ApiException.conflict("Kjo shitje ka kthime dhe nuk mund të anulohet.");
        fiscal.followUp(coupon, id, true, Once.late().isPresent());
        db.exec("update sales set status = 'voided', voided_by = :u, voided_at = :at, void_reason = :r where id = :id", "at", Once.at(), "u", Ctx.user().id(), "r", reason, "id", id);
        for (var i : db.list("select product_id, qty, unit_cost from sale_items where sale_id = :id order by product_id", "id", id))
            stock.move(s.id("storeId"), i.id("productId"), "void", i.num("qty"), i.num("unitCost"), id, reason);
        var credit = db.one("select coalesce(sum(amount), 0) as a from sale_payments where sale_id = :id and method = 'credit'", "id", id).num("a");
        if (credit.signum() > 0) ledger(s.id("customerId"), "void", credit.negate(), id, "Anulim i shitjes #" + s.get("number"));
        fiscal.keep(coupon, FiscalService.CANCEL, s.id("storeId"), id, null, s.num("total"), Once.late().isPresent());
        invoices.credit(id, null, reason);
        audit.log("sale.void", s.id("storeId"), id, "Anuloi shitjen #" + s.get("number") + " (" + Money.fmt(s.num("total")) + "): " + reason);
    }

    public Map<String, Object> giveBack(UUID saleId, Return in) {
        var dup = db.find("select id, total from returns where id = :id", "id", in.id());
        if (dup.isPresent()) return Map.of("id", in.id(), "total", dup.get().num("total"));
        // Para cash nga sirtari: kyç turnin e tanishëm para shitjes.
        UUID shift = in.method().equals("cash") ? shifts.requireOpen(in.registerId())
                : in.registerId() == null ? null : db.find("select id from shifts where register_id = :r and closed_at is null", "r", in.registerId()).map(x -> x.id("id")).orElse(null);
        // Klienti para shitjes, si te fatura e muajit: rendi i njëjtë kudo, që dy veprime të mos e presin njëri-tjetrin.
        if (in.method().equals("credit")) db.list("select id from customers where id = (select customer_id from sales where id = :s) for no key update", "s", saleId);
        var s = db.one("select * from sales where id = :id for no key update", "id", saleId);
        UUID store = Ctx.store(s.id("storeId"));
        if (shift != null && !db.one("select store_id from shifts where id = :s", "s", shift).id("storeId").equals(store)) throw ApiException.bad("Arka i takon një pike tjetër.");
        if (s.str("status").equals("voided")) throw ApiException.conflict("Shitja është anuluar.");

        record Line(Db.Row item, BigDecimal qty, BigDecimal total, BigDecimal vat, BigDecimal cost) {}
        List<Line> lines = new ArrayList<>();
        BigDecimal total = Money.ZERO;
        var seen = new HashSet<UUID>();
        for (ReturnItem r : in.items()) {
            if (!seen.add(r.saleItemId())) throw ApiException.bad("Artikulli përsëritet.");
            var i = db.one("select * from sale_items where id = :i and sale_id = :s", "i", r.saleItemId(), "s", saleId);
            BigDecimal before = i.num("returnedQty"), after = before.add(r.qty());
            if (after.compareTo(i.num("qty")) > 0) throw ApiException.bad("«" + i.str("name") + "»: sasia e kthyer është më e madhe se ajo e shitur.");
            // Diferenca e shumave të rrumbullakuara: disa kthime të pjesshme japin gjithmonë saktësisht totalin.
            BigDecimal t = part(i, "total", before, after);
            lines.add(new Line(i, r.qty(), t, part(i, "vat", before, after), part(i, "cost", before, after)));
            total = total.add(t);
        }
        if (in.method().equals("credit")) {
            if (s.id("customerId") == null) throw ApiException.bad("Kjo shitje nuk ka klient me borxh.");
            if (balance(s.id("customerId")).compareTo(total) < 0) throw ApiException.bad("Borxhi i klientit është më i vogël se kthimi. Zgjidhni cash.");
        }
        if (s.get("doc") != null && in.method().equals("cash") && total.compareTo(InvoiceService.CASH_LIMIT) > 0 && Once.late().isEmpty())
            throw ApiException.conflict("Mbi 300 € biznesit i kthehen paratë vetëm në kartelë ose zbriten nga borxhi (ligji 08/L-257, neni 6.9).");
        fiscal.followUp(in.fiscal(), saleId, false, Once.late().isPresent());
        db.exec("insert into returns (id, sale_id, store_id, shift_id, user_id, method, total, restock, reason, created_at) values (:id, :s, :st, :sh, :u, :m, :t, :r, :n, :at)",
                "id", in.id(), "s", saleId, "st", store, "sh", shift, "u", Ctx.user().id(), "m", in.method(), "t", total, "r", in.restock(), "n", in.reason(), "at", Once.at());
        for (Line l : lines) {
            db.exec("""
                    insert into return_items (return_id, sale_item_id, product_id, qty, total, vat_rate, unit_cost, vat, cost) values (:r, :i, :p, :q, :t, :v, :c, :vat, :cost)""",
                    "r", in.id(), "i", l.item().id("id"), "p", l.item().id("productId"), "q", l.qty(), "t", l.total(), "v", l.item().num("vatRate"), "c", l.item().num("unitCost"), "vat", l.vat(), "cost", l.cost());
            db.exec("update sale_items set returned_qty = returned_qty + :q where id = :i", "q", l.qty(), "i", l.item().id("id"));
        }
        if (in.restock()) lines.stream().sorted(Comparator.comparing(l -> l.item().id("productId")))
                .forEach(l -> stock.move(store, l.item().id("productId"), "return", l.qty(), l.item().num("unitCost"), in.id(), in.reason()));
        if (in.method().equals("cash") && total.signum() > 0) shifts.cash(shift, "refund", total.negate(), "Kthim i shitjes #" + s.get("number"), in.id());
        if (in.method().equals("credit")) ledger(s.id("customerId"), "return", total.negate(), in.id(), "Kthim i shitjes #" + s.get("number"));
        fiscal.keep(in.fiscal(), FiscalService.RETURN, store, saleId, in.id(), total, Once.late().isPresent());
        if (total.signum() > 0) invoices.credit(saleId, in.id(), in.reason());
        audit.log("sale.return", store, saleId, "Kthim " + Money.fmt(total) + " nga shitja #" + s.get("number") + ": " + in.reason());
        return Map.of("id", in.id(), "total", total);
    }

    private static BigDecimal part(Db.Row item, String field, BigDecimal before, BigDecimal after) {
        return upTo(item, field, after).subtract(upTo(item, field, before));
    }

    private static BigDecimal upTo(Db.Row item, String field, BigDecimal qty) {
        return item.num(field).multiply(qty).divide(item.num("qty"), 2, java.math.RoundingMode.HALF_UP);
    }
}
