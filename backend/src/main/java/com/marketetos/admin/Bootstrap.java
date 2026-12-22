package com.marketetos.admin;

import com.marketetos.core.*;
import com.marketetos.pos.SaleService;
import com.marketetos.pos.SaleService.*;
import com.marketetos.pos.ShiftService;
import com.marketetos.stock.StockService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.math.BigDecimal;
import java.time.*;
import java.util.*;

/** Nisja e parë: krijon Super Admin-in dhe, vetëm me APP_DEMO=true, një market prove. */
@Component
public class Bootstrap implements ApplicationRunner {
    private static final Logger log = LoggerFactory.getLogger(Bootstrap.class);
    /** Fjalëkalimi i versioneve të para, që e di kushdo: llogaritë demo që e kanë ende marrin një të ri. */
    private static final String OLD_DEMO = "demo1234";
    private static final String DEMO_USERS = "kind <> 'super_admin' and lower(username) in ('pronari', 'arketari', 'depoisti')";

    private final Db db;
    private final AppProps props;
    private final PasswordEncoder encoder;
    private final BusinessSetup setup;
    private final StockService stock;
    private final ShiftService shifts;
    private final SaleService sales;
    private final TransactionTemplate tx;

    public Bootstrap(Db db, AppProps props, PasswordEncoder encoder, BusinessSetup setup, StockService stock, ShiftService shifts, SaleService sales, PlatformTransactionManager tm) {
        this.db = db;
        this.props = props;
        this.encoder = encoder;
        this.setup = setup;
        this.stock = stock;
        this.shifts = shifts;
        this.sales = sales;
        this.tx = new TransactionTemplate(tm);
    }

    @Override
    public void run(ApplicationArguments args) {
        if (db.find("select id from users where kind = 'super_admin'").isEmpty()) {
            boolean given = props.adminPassword() != null && !props.adminPassword().isBlank();
            String password = given ? props.adminPassword() : UUID.randomUUID().toString().replace("-", "").substring(0, 14);
            // Fjalëkalimi i dhënë te .env që gjendet lehtë vlen vetëm për kyçjen e parë.
            boolean change = !given || com.marketetos.auth.Passwords.weak(password, props.adminUsername());
            db.exec("insert into users (kind, username, full_name, password_hash, must_change_password) values ('super_admin', :u, 'Super Admin', :h, :m)",
                    "u", props.adminUsername(), "h", encoder.encode(password), "m", change);
            if (given) log.info("U krijua Super Admin «{}»", props.adminUsername());
            else log.warn("U krijua Super Admin «{}» me fjalëkalimin e përkohshëm: {} (ndryshojeni në kyçjen e parë)", props.adminUsername(), password);
        }
        if (!props.demo()) return;
        log.warn("APP_DEMO=true: market demo për prova. Mos e përdorni në serverin e vërtetë.");
        boolean given = props.demoPassword() != null && !props.demoPassword().isBlank();
        String password = given ? props.demoPassword() : random();
        if (db.find("select id from users where lower(username) = 'pronari'").isEmpty()) {
            demo(password);
            log.warn("U krijua marketi demo: pronari / arketari / depoisti, fjalëkalimi «{}»", password);
        } else renew(password, given);
    }

    /** Fjalëkalimi te .env vlen gjithmonë për llogaritë demo; pa të, ndërrohet vetëm ai i vjetri që e di kushdo. */
    private void renew(String password, boolean given) {
        int changed = 0;
        for (var u : db.list("select id, password_hash from users where " + DEMO_USERS)) {
            if (given ? encoder.matches(password, u.str("passwordHash")) : !encoder.matches(OLD_DEMO, u.str("passwordHash"))) continue;
            db.exec("update users set password_hash = :h where id = :id", "h", encoder.encode(password), "id", u.id("id"));
            db.exec("delete from sessions where user_id = :id", "id", u.id("id"));
            changed++;
        }
        if (changed > 0) log.warn("Llogaritë demo morën fjalëkalim të ri: «{}»", password);
    }

    /** P.sh. «k7mp-x3dn-w9ta»: lehtë për ta shkruar, pa shenja që ngatërrohen (0/o, 1/l). */
    private static String random() {
        String abc = "abcdefghjkmnpqrstuvwxyz23456789";
        var rnd = new java.security.SecureRandom();
        var s = new StringBuilder();
        for (int i = 0; i < 12; i++) s.append(i > 0 && i % 4 == 0 ? "-" : "").append(abc.charAt(rnd.nextInt(abc.length())));
        return s.toString();
    }

    private void demo(String password) {
        String hash = encoder.encode(password);
        UUID business = setup.create("Market Demo", "+383 44 000 000", "Rr. e Dëshmorëve 12", "standard", LocalDate.now().plusYears(1), "Pronari Demo", "pronari", hash, false);
        UUID owner = db.one("select id from users where business_id = :b", "b", business).id("id");
        UUID store = db.one("select id from stores where business_id = :b", "b", business).id("id");
        UUID register = db.one("select id from registers where store_id = :s", "s", store).id("id");
        try {
            Ctx.set(new CurrentUser(owner, business, "owner", "Pronari Demo", "pronari", Perm.ALL, Set.of(store), "Europe/Belgrade", false, false));
            tx.executeWithoutResult(t -> seed(store, register, hash));
        } finally {
            Ctx.clear();
        }
        // Shpërndaj shitjet nëpër ditët e kaluara, që raportet të kenë çfarë të tregojnë.
        db.exec("update sales s set sold_at = least(now(), h.opened_at + make_interval(mins => 5 + (s.number * 37 % 700)::int)) from shifts h where h.id = s.shift_id and s.business_id = :b", "b", business);
        db.exec("update stock_movements m set created_at = s.sold_at from sales s where s.id = m.ref_id and m.type = 'sale' and m.business_id = :b", "b", business);
        db.exec("update shifts set closed_at = opened_at + interval '13 hours' where closed_at is not null and business_id = :b", "b", business);
    }

    private void seed(UUID store, UUID register, String hash) {
        for (String[] u : new String[][]{{"arketari", "Arta Krasniqi", "Arkëtar"}, {"depoisti", "Blerim Gashi", "Depoist"}}) {
            UUID id = db.one("insert into users (kind, username, full_name, password_hash, all_stores) values ('staff', :u, :n, :h, true) returning id", "u", u[0], "n", u[1], "h", hash).id("id");
            db.exec("insert into user_roles (user_id, role_id) select :u, id from roles where name = :r", "u", id, "r", u[2]);
        }
        // emri | kategoria | njësia | shitja | blerja | min | stoku | barkodi | i shpejtë | kodi i peshores
        String[] rows = {
                "Bukë e bardhë 500g|Bukë|copë|0.60|0.42|20|65||q|", "Kifle|Bukë|copë|0.35|0.20|15|48||q|", "Qumësht 1L|Bulmet|copë|1.19|0.92|24|80|3830001000011||",
                "Kos 500g|Bulmet|copë|0.89|0.64|12|40|3830001000028||", "Djathë i bardhë|Bulmet|kg|6.90|5.10|4|14.5||q|101", "Vezë (10 copë)|Bulmet|pako|2.20|1.75|10|30|3830001000035||",
                "Domate|Pemë e perime|kg|1.49|0.95|8|32.4||q|201", "Mollë|Pemë e perime|kg|0.99|0.55|8|41||q|202", "Banane|Pemë e perime|kg|1.39|0.98|8|5.2||q|203", "Patate|Pemë e perime|kg|0.69|0.38|15|88||q|204",
                "Coca-Cola 1.5L|Pije|copë|1.70|1.25|24|96|5449000000439||", "Ujë 1.5L|Pije|copë|0.45|0.24|36|18|3830001000042|q|", "Lëng portokalli 1L|Pije|copë|1.35|0.96|12|34|3830001000059||", "Kafe turke 200g|Pije|copë|2.60|2.05|8|22|3830001000066||",
                "Vaj luledielli 1L|Ushqimore|copë|1.95|1.58|12|44|3830001000073||", "Sheqer 1kg|Ushqimore|copë|1.15|0.93|12|50|3830001000080||", "Oriz 1kg|Ushqimore|copë|1.85|1.38|10|37|3830001000097||", "Makarona 500g|Ushqimore|copë|0.85|0.58|12|60|3830001000103||", "Miell 5kg|Ushqimore|copë|3.40|2.70|8|6|3830001000110||",
                "Çokollatë 100g|Ëmbëlsira|copë|1.25|0.86|15|52|3830001000127||", "Biskota 250g|Ëmbëlsira|copë|1.05|0.72|12|46|3830001000134||", "Detergjent rrobash 3kg|Higjienë|copë|8.90|6.85|4|13|3830001000141||", "Letër higjienike (8)|Higjienë|pako|2.75|2.05|8|27|3830001000158||", "Shampo 400ml|Higjienë|copë|3.10|2.25|5|16|3830001000165||"};
        Map<String, UUID> cats = new HashMap<>();
        List<UUID> ids = new ArrayList<>();
        List<BigDecimal> prices = new ArrayList<>();
        List<Boolean> kg = new ArrayList<>();
        for (String row : rows) {
            String[] f = row.split("\\|", -1);
            UUID cat = cats.computeIfAbsent(f[1], n -> db.one("insert into categories (name) values (:n) returning id", "n", n).id("id"));
            UUID id = db.one("""
                    insert into products (name, category_id, unit, sale_price, cost_price, min_stock, quick, scale_code, vat_rate, created_at)
                    values (:n, :c, :u, :s, :k, :m, :q, nullif(:sc, ''), :v, now() - interval '90 days') returning id""", "n", f[0], "c", cat, "u", f[2], "s", new BigDecimal(f[3]), "k", new BigDecimal(f[4]),
                    "m", new BigDecimal(f[5]), "q", f[8].equals("q"), "sc", f[9], "v", new BigDecimal(List.of("Bukë", "Bulmet", "Ushqimore").contains(f[1]) ? 8 : 18)).id("id");
            if (!f[7].isEmpty()) db.exec("insert into product_barcodes (barcode, product_id) values (:b, :p)", "b", f[7], "p", id);
            ids.add(id);
            prices.add(new BigDecimal(f[3]));
            kg.add(f[2].equals("kg"));
        }
        Random rnd = new Random(7);
        UUID customer = db.one("insert into customers (name, phone, credit_limit) values ('Agim Berisha', '+383 44 000 111', 150) returning id").id("id");
        db.exec("insert into customers (name, phone) values ('Familja Hoxha', '+383 44 000 222')");
        ZoneId zone = ZoneId.of("Europe/Belgrade");
        for (int d = 13; d >= 0; d--) {
            Instant open = LocalDate.now(zone).minusDays(d).atTime(7, 0).atZone(zone).toInstant();
            if (open.isAfter(Instant.now())) open = Instant.now().minusSeconds(60);
            UUID shift = shifts.open(UUID.randomUUID(), register, new BigDecimal("50.00"), open, null);
            for (int n = 14 + rnd.nextInt(12); n > 0; n--) {
                List<Item> items = new ArrayList<>();
                BigDecimal total = Money.ZERO;
                for (int k = 1 + rnd.nextInt(6); k > 0; k--) {
                    int i = Math.min(rnd.nextInt(ids.size()), rnd.nextInt(ids.size()));
                    BigDecimal q = kg.get(i) ? BigDecimal.valueOf(300 + rnd.nextInt(1500), 3) : BigDecimal.valueOf(1 + rnd.nextInt(3));
                    items.add(new Item(ids.get(i), q, prices.get(i), null));
                    total = total.add(Money.round(q.multiply(prices.get(i))));
                }
                boolean credit = rnd.nextInt(30) == 0 && total.compareTo(new BigDecimal(20)) < 0;
                String method = credit ? "credit" : rnd.nextInt(4) == 0 ? "card" : "cash";
                sales.sell(new Sale(UUID.randomUUID(), register, shift, credit ? customer : null, null, null, false, items, List.of(new Pay(method, total)), null, null));
            }
            if (d > 0) {
                BigDecimal e = shifts.expected(shift);
                BigDecimal counted = d == 4 ? e.subtract(new BigDecimal("10.00")) : d == 9 ? e.add(new BigDecimal("2.50")) : e;
                db.exec("update shifts set closed_at = now(), closed_by = :u, expected_cash = :e, counted_cash = :c where id = :s", "u", Ctx.user().id(), "e", e, "c", counted, "s", shift);
            }
        }
        UUID supplier = db.one("insert into suppliers (name, contact, phone) values ('Distributori Qendror', 'Ilir', '+383 44 000 333') returning id").id("id");
        UUID purchase = db.one("""
                insert into purchases (id, store_id, supplier_id, number, invoice_number, invoice_date, due_date, total, paid, created_by)
                values (gen_random_uuid(), :s, :u, 1, 'F-2041', current_date - 6, current_date + 9, 201.84, 50, :o) returning id""", "s", store, "u", supplier, "o", Ctx.user().id()).id("id");
        db.exec("update stores set last_doc_no = 1 where id = :s", "s", store);
        for (int i = 0; i < rows.length; i++) {
            String[] f = rows[i].split("\\|", -1);
            // Vendos stokun përfundimtar të demonstrimit, pas shitjeve të gjeneruara.
            stock.set(store, ids.get(i), "initial", new BigDecimal(f[6]), new BigDecimal(f[4]), null, "Stoku fillestar (demo)");
            db.exec("insert into supplier_products (supplier_id, product_id, price) values (:s, :p, :c)", "s", supplier, "p", ids.get(i), "c", new BigDecimal(f[4]));
            if (f[1].equals("Bulmet")) db.exec("insert into purchase_items (purchase_id, product_id, qty, unit_cost, expiry_date) values (:u, :p, 24, :c, current_date + :d)", "u", purchase, "p", ids.get(i), "c", new BigDecimal(f[4]), "d", 4 + i * 3);
        }
        for (Object[] e : new Object[][]{{"Rryma", "86.40", 5}, {"Qiraja", "350.00", 12}, {"Transporti", "24.00", 2}})
            db.exec("insert into expenses (id, store_id, category, amount, method, spent_on, user_id) values (gen_random_uuid(), :s, :c, :a, 'bank', current_date - :d, :u)", "s", store, "c", e[0], "a", new BigDecimal((String) e[1]), "d", e[2], "u", Ctx.user().id());
    }
}
