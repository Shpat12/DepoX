package com.marketetos;

import com.marketetos.core.Access;
import com.marketetos.core.Db;
import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.flyway.autoconfigure.FlywayMigrationStrategy;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.context.ApplicationContext;
import org.springframework.context.annotation.Bean;
import org.springframework.core.annotation.AnnotatedElementUtils;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.ClassUtils;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.math.BigDecimal;
import java.net.URI;
import java.net.http.*;
import java.time.LocalDate;
import java.util.*;
import java.util.concurrent.Executors;

import static org.junit.jupiter.api.Assertions.*;

/** Teste të plota HTTP → Spring → PostgreSQL. Çdo test krijon marketet e veta, pra nuk varen nga njëri-tjetri. */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("test")
class ApiTest {
    @TestConfiguration
    static class CleanDb {
        @Bean
        FlywayMigrationStrategy clean() { return f -> { f.clean(); f.migrate(); }; }
    }

    @LocalServerPort int port;
    @Autowired ObjectMapper json;
    @Autowired Db db;
    @Autowired ApplicationContext app;
    private final HttpClient http = HttpClient.newHttpClient();

    record Res(int status, JsonNode body) {
        JsonNode ok() { assertEquals(200, status, () -> String.valueOf(body)); return body; }
        Res fails(int s) { assertEquals(s, status, () -> String.valueOf(body)); return this; }
    }

    class Client {
        String token;
        String key, at;
        /** Dërgim nga radha e pajisjes: me çelës, dhe me kohën kur ndodhi. */
        Res queued(String key, String at, String path, Object body) {
            this.key = key;
            this.at = at;
            try { return post(path, body); } finally { this.key = this.at = null; }
        }
        Res call(String method, String path, Object body) {
            try {
                var b = HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Content-Type", "application/json")
                        .method(method, body == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)));
                if (token != null) b.header("Authorization", "Bearer " + token);
                if (from != null) b.header("X-Forwarded-For", from);
                if (key != null) b.header("Idempotency-Key", key);
                if (at != null) b.header("Happened-At", at);
                var r = http.send(b.build(), HttpResponse.BodyHandlers.ofString());
                return new Res(r.statusCode(), r.body().isEmpty() ? null : json.readTree(r.body()));
            } catch (Exception e) { throw new RuntimeException(e); }
        }
        Res get(String p) { return call("GET", p, null); }
        Res post(String p, Object b) { return call("POST", p, b); }
        Res put(String p, Object b) { return call("PUT", p, b); }
        Client login(String u, String p) { token = post("/auth/login", Map.of("username", u, "password", p)).ok().get("token").asString(); return this; }
        Client loginAndChange(String u, String p) {
            login(u, p);
            post("/auth/password", Map.of("current", p, "next", p + "-ri")).ok();
            return this;
        }
    }

    /** Një market i gatshëm: pronari i kyçur, një produkt 1.99 € dhe arka e hapur me 50 €. */
    class Market {
        final String tag = UUID.randomUUID().toString().substring(0, 8);
        final Client owner = new Client();
        final String businessId, store, register, product, shift = UUID.randomUUID().toString();
        Market() {
            businessId = admin().post("/admin/businesses", Map.of("name", "M" + tag, "ownerName", "Pronari", "username", "own" + tag, "password", "fjalekalim1", "trialMonths", 1)).ok().get("id").asString();
            owner.loginAndChange("own" + tag, "fjalekalim1");
            store = owner.get("/auth/me").ok().get("stores").get(0).get("id").asString();
            register = owner.get("/settings/registers").ok().get(0).get("id").asString();
            product = product("Qumësht", "1.99", "1.00", "10");
            owner.post("/shifts/open", Map.of("id", shift, "registerId", register, "openingFloat", 50)).ok();
        }
        String product(String name, String price, String cost, String stock) {
            return owner.post("/products", Map.of("name", name, "unit", "copë", "salePrice", price, "costPrice", cost, "vatRate", 18, "storeId", store, "initialStock", stock)).ok().get("id").asString();
        }
        Map<String, Object> sale(String qty, String price, String method, String amount) {
            return new HashMap<>(Map.of("id", UUID.randomUUID().toString(), "registerId", register, "shiftId", shift, "items", List.of(Map.of("productId", product, "qty", qty, "unitPrice", price)),
                    "payments", List.of(Map.of("method", method, "amount", amount))));
        }
        BigDecimal stock() {
            for (JsonNode p : owner.get("/products?storeId=" + store).ok()) if (p.get("id").asString().equals(product)) return p.get("qty").decimalValue();
            throw new AssertionError();
        }
        BigDecimal expected() { return owner.get("/shifts/" + shift).ok().get("expectedCash").decimalValue(); }
        Client staff(String name, List<String> perms) {
            owner.post("/staff", Map.of("fullName", name, "username", name + tag, "password", "fjalekalim1", "active", true, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", perms, "denied", List.of())).ok();
            return new Client().loginAndChange(name + tag, "fjalekalim1");
        }
        String staffId(String name) {
            for (JsonNode u : owner.get("/staff").ok()) if (u.get("username").asString().equals(name + tag)) return u.get("id").asString();
            throw new AssertionError();
        }
    }

    /** Çdo test me shumë kyçje vjen nga një rrjet i vetin, që kufiri i njërit të mos e ndalë tjetrin. */
    private static String from;
    private static String adminToken, adminSecret;
    /** Super Admin-i punon vetëm me dy hapat e ndezur; kodi i telefonit vlen një herë, prandaj testet ndajnë një kyçje. */
    private synchronized Client admin() {
        Client c = new Client();
        if (adminToken == null) {
            c.login("admin", "admin-test-1");
            assertEquals("two_step_required", c.get("/admin/businesses").fails(403).body().get("code").asString());
            adminSecret = c.post("/auth/two-step/start", Map.of("password", "admin-test-1")).ok().get("secret").asString();
            c.post("/auth/two-step/confirm", Map.of("code", code(adminSecret, 0))).ok();
            adminToken = c.token;
        }
        c.token = adminToken;
        return c;
    }
    /** Kodi i telefonit; plus = sa hapa 30-sekondësh përpara. */
    static String code(String secret, int plus) { return com.marketetos.auth.Totp.code(secret, System.currentTimeMillis() / 30_000 + plus); }

    static void eq(String expected, BigDecimal actual) { assertEquals(0, new BigDecimal(expected).compareTo(actual), () -> "pritej " + expected + ", erdhi " + actual); }

    @Test
    void everyEndpointDeclaresAccessAndRunsInsideATenantTransaction() {
        for (Object bean : app.getBeansWithAnnotation(RestController.class).values()) {
            Class<?> c = ClassUtils.getUserClass(bean);
            if (!c.getName().startsWith("com.marketetos.")) continue;
            boolean business = false;
            for (var m : c.getDeclaredMethods()) {
                if (!AnnotatedElementUtils.hasAnnotation(m, RequestMapping.class)) continue;
                Access a = m.getAnnotation(Access.class);
                assertNotNull(a, "Pa @Access: " + m);
                business |= a.kind() == Access.Kind.BUSINESS;
            }
            // Pa transaksion lejohet vetëm kur klasa nuk ka si ta prekë databazën: asnjë varësi nga jashtë.
            if (c == com.marketetos.supply.ReadController.class) {
                for (var k : c.getDeclaredConstructors()) assertEquals(0, k.getParameterCount(), "Kjo klasë punon pa RLS dhe nuk guxon të marrë shërbime");
                for (var f : c.getDeclaredFields()) assertNull(f.getAnnotation(org.springframework.beans.factory.annotation.Autowired.class), "" + f);
                continue;
            }
            if (business) assertNotNull(c.getAnnotation(Transactional.class), "Pa @Transactional (pa RLS): " + c);
        }
    }

    @Test
    void tenantsCannotSeeOrTouchEachOther() {
        Market a = new Market(), b = new Market();
        a.owner.post("/sales", a.sale("1", "1.99", "cash", "1.99")).ok();
        String saleA = a.owner.get("/sales").ok().get("rows").get(0).get("id").asString();

        assertEquals(1, b.owner.get("/products").ok().size());
        assertEquals(0, b.owner.get("/sales").ok().get("rows").size());
        b.owner.get("/sales/" + saleA).fails(404);
        b.owner.get("/shifts/" + a.shift).fails(404);
        b.owner.get("/products?storeId=" + a.store).fails(403);
        b.owner.put("/products/" + a.product + "/price", Map.of("salePrice", 1)).fails(404);
        b.owner.post("/stock/adjust", Map.of("storeId", b.store, "productId", a.product, "type", "adjust", "qty", 5, "note", "x")).fails(404);
        // Lidhja me një kategori të huaj bie te çelësi i huaj i përbërë, jo vetëm te kodi.
        String catA = a.owner.post("/categories", Map.of("name", "K")).ok().get("id").asString();
        b.owner.post("/products", Map.of("name", "X", "unit", "copë", "salePrice", 1, "vatRate", 18, "categoryId", catA)).fails(400);
        b.owner.get("/admin/businesses").fails(403);
        admin().get("/products").fails(403);
        new Client().get("/products").fails(401);
    }

    @Test
    void databaseItselfRefusesRowsWithoutTenant() {
        new Market();
        var tx = new org.springframework.transaction.support.TransactionTemplate(app.getBean(org.springframework.transaction.PlatformTransactionManager.class));
        tx.executeWithoutResult(s -> {
            db.exec("set local role app_tenant");
            assertEquals(0, db.one("select count(*) as c from products").lng("c"));
            assertEquals(0, db.one("select count(*) as c from users").lng("c"));
        });
    }

    @Test
    void sameSaleSentTwiceCountsOnce() {
        Market m = new Market();
        var sale = m.sale("3", "1.99", "cash", "5.97");
        assertFalse(m.owner.post("/sales", sale).ok().get("duplicate").asBoolean());
        assertTrue(m.owner.post("/sales", sale).ok().get("duplicate").asBoolean());
        eq("7", m.stock());
        eq("55.97", m.expected());
        assertEquals(1, m.owner.get("/sales").ok().get("totals").get("count").asInt());
    }

    @Test
    void concurrentSalesKeepStockCashAndNumbersExact() throws Exception {
        Market m = new Market();
        try (var pool = Executors.newFixedThreadPool(8)) {
            var jobs = new ArrayList<java.util.concurrent.Callable<Res>>();
            for (int i = 0; i < 40; i++) jobs.add(() -> m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")));
            for (var f : pool.invokeAll(jobs)) f.get().ok();
        }
        eq("-30", m.stock());
        eq("129.60", m.expected());
        var rows = m.owner.get("/sales").ok().get("rows");
        var numbers = new HashSet<Integer>();
        rows.forEach(r -> numbers.add(r.get("number").asInt()));
        assertEquals(40, numbers.size());
    }

    @Test
    void offlineSaleSurvivesPriceChangeMissingShiftAndClosedTill() {
        Market m = new Market();
        m.owner.put("/products/" + m.product + "/price", Map.of("salePrice", "2.50")).ok();
        Client cashier = m.staff("ark", List.of("pos.sell"));
        cashier.post("/sales", m.sale("1", "1.99", "cash", "1.99")).fails(409);

        var late = m.sale("1", "1.99", "cash", "1.99");
        late.put("offline", true);
        late.put("soldAt", "2026-01-05T10:00:00Z");
        late.put("shiftId", UUID.randomUUID().toString()); // turn i hapur pa internet, i panjohur për serverin
        cashier.post("/sales", late).ok();
        eq("51.99", m.expected());

        m.owner.post("/shifts/" + m.shift + "/close", Map.of("countedCash", "53.98")).ok();
        var afterClose = m.sale("1", "1.99", "cash", "1.99");
        afterClose.put("offline", true);
        cashier.post("/sales", afterClose).ok();
        var shift = m.owner.get("/shifts/" + m.shift).ok();
        eq("53.98", shift.get("expectedCash").decimalValue());
        eq("0", shift.get("difference").decimalValue());
        cashier.post("/sales", m.sale("1", "2.50", "cash", "2.50")).fails(409);
    }

    @Test
    void closingTheTillRecordsTheDifferenceAndHidesExpectedFromCashier() {
        Market m = new Market();
        Client cashier = m.staff("ark", List.of("pos.sell"));
        m.owner.post("/shifts/" + m.shift + "/close", Map.of("countedCash", 50)).ok();
        String shift = UUID.randomUUID().toString();
        cashier.post("/shifts/open", Map.of("id", shift, "registerId", m.register, "openingFloat", 100)).ok();
        var sale = m.sale("2", "1.99", "cash", "3.98");
        sale.put("shiftId", shift);
        cashier.post("/sales", sale).ok();
        cashier.post("/shifts/" + shift + "/cash", Map.of("type", "out", "amount", 20, "note", "te pronari")).ok();
        var blind = cashier.get("/shifts/" + shift).ok();
        assertTrue(blind.get("blind").asBoolean());
        assertTrue(blind.get("expectedCash").isNull());
        assertNull(blind.get("payments"));
        var closed = cashier.post("/shifts/" + shift + "/close", Map.of("countedCash", "73.98")).ok();
        eq("83.98", closed.get("expectedCash").decimalValue());
        eq("-10.00", closed.get("difference").decimalValue());
        assertTrue(m.owner.get("/audit?type=shift").ok().get(0).get("summary").asString().contains("-10,00"));
    }

    @Test
    void partialReturnsAddUpToExactlyTheSaleTotal() {
        Market m = new Market();
        var sale = m.sale("3", "1.99", "cash", "5.00");
        sale.put("items", List.of(Map.of("productId", m.product, "qty", 3, "unitPrice", "1.99", "discount", "0.97")));
        m.owner.post("/sales", sale).ok();
        String item = m.owner.get("/sales/" + sale.get("id")).ok().get("items").get(0).get("id").asString();
        BigDecimal sum = BigDecimal.ZERO;
        for (int i = 0; i < 3; i++)
            sum = sum.add(m.owner.post("/sales/" + sale.get("id") + "/return", Map.of("id", UUID.randomUUID().toString(), "registerId", m.register, "reason", "prishur", "method", "cash", "restock", true,
                    "items", List.of(Map.of("saleItemId", item, "qty", 1)))).ok().get("total").decimalValue());
        eq("5.00", sum);
        eq("50.00", m.expected());
        eq("10", m.stock());
        m.owner.post("/sales/" + sale.get("id") + "/return", Map.of("id", UUID.randomUUID().toString(), "registerId", m.register, "reason", "x", "method", "cash", "items", List.of(Map.of("saleItemId", item, "qty", 1)))).fails(400);
        m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "x")).fails(409);
    }

    @Test
    void voidRestoresStockCashAndDebt() {
        Market m = new Market();
        String c = m.owner.post("/customers", Map.of("name", "Agimi", "creditLimit", 5)).ok().get("id").asString();
        var sale = m.sale("2", "1.99", "credit", "3.98");
        sale.put("customerId", c);
        m.owner.post("/sales", sale).ok();
        var over = m.sale("1", "1.99", "credit", "1.99");
        over.put("customerId", c);
        m.owner.post("/sales", over).fails(409);
        eq("3.98", m.owner.get("/customers/" + c).ok().get("balance").decimalValue());
        eq("50.00", m.expected());
        m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "gabim")).ok();
        eq("0", m.owner.get("/customers/" + c).ok().get("balance").decimalValue());
        eq("10", m.stock());
        m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "gabim")).fails(409);
    }

    @Test
    void receivingGoodsUpdatesAverageCostDebtTillAndExpiry() {
        Market m = new Market();
        String s = m.owner.post("/supply/suppliers", Map.of("name", "Distributori")).ok().get("id").asString();
        String expiry = java.time.LocalDate.now().plusDays(5).toString();
        var in = Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 10, "unitCost", 2, "expiryDate", expiry)),
                "paidNow", 5, "payMethod", "till", "registerId", m.register);
        m.owner.post("/supply/purchases", in).ok();
        m.owner.post("/supply/purchases", in).ok(); // ridërgim
        eq("20", m.stock());
        eq("45.00", m.expected());
        eq("1.5", m.owner.get("/products").ok().get(0).get("costPrice").decimalValue());
        eq("15", m.owner.get("/supply/suppliers").ok().get(0).get("debt").decimalValue());
        eq("10", m.owner.get("/stock/expiring?days=10").ok().get(0).get("qty").decimalValue());
        m.owner.post("/supply/payments", Map.of("id", UUID.randomUUID().toString(), "supplierId", s, "storeId", m.store, "amount", 16, "method", "bank")).fails(400);
        m.owner.post("/supply/payments", Map.of("id", UUID.randomUUID().toString(), "supplierId", s, "storeId", m.store, "amount", 15, "method", "bank")).ok();
        eq("0", m.owner.get("/supply/suppliers").ok().get(0).get("debt").decimalValue());
    }

    @Test
    void profitIsNetOfVatExpensesAndLosses() {
        Market m = new Market();
        String p = m.product("Test", "2.36", "1.18", "10");
        var sale = m.sale("1", "1", "cash", "4.72");
        sale.put("items", List.of(Map.of("productId", p, "qty", 2, "unitPrice", "2.36")));
        m.owner.post("/sales", sale).ok();
        m.owner.post("/expenses", Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "category", "Rryma", "amount", "0.50", "method", "bank")).ok();
        m.owner.post("/stock/adjust", Map.of("storeId", m.store, "productId", p, "type", "waste", "qty", 1, "note", "skaduar")).ok();
        String d = java.time.LocalDate.now(java.time.ZoneId.of("Europe/Belgrade")).toString();
        var f = m.owner.get("/reports/finance?from=" + d + "&to=" + d).ok();
        eq("4.72", f.get("revenue").decimalValue());
        eq("0.72", f.get("vat").decimalValue());
        eq("2.00", f.get("profit").decimalValue());
        eq("1.00", f.get("losses").decimalValue());
        eq("0.50", f.get("netProfit").decimalValue());
    }

    @Test
    void privilegesAreEnforcedAndCannotBeEscalated() {
        Market m = new Market();
        Client cashier = m.staff("ark", List.of("pos.sell"));
        cashier.get("/reports/finance?from=2026-01-01&to=2026-01-01").fails(403);
        cashier.get("/staff").fails(403);
        assertNull(cashier.get("/products").ok().get(0).get("costPrice"));
        assertEquals(0, cashier.get("/sales").ok().get("rows").size());
        var discounted = m.sale("1", "1.99", "cash", "0.99");
        discounted.put("items", List.of(Map.of("productId", m.product, "qty", 1, "unitPrice", "1.99", "discount", "1.00")));
        cashier.post("/sales", discounted).fails(403);

        Client hr = m.staff("hr", List.of("staff.manage", "pos.sell"));
        var evil = new HashMap<String, Object>(Map.of("fullName", "X", "username", "x" + m.tag, "password", "fjalekalim1", "active", true, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", List.of("reports.view"), "denied", List.of()));
        hr.post("/staff", evil).fails(403);
        evil.put("granted", List.of("staff.manage"));
        hr.put("/staff/" + m.staffId("hr"), evil).fails(403);
        String manager = null;
        for (JsonNode r : hr.get("/staff/roles").ok()) if (r.get("name").asString().equals("Menaxher")) manager = r.get("id").asString();
        evil.put("roleIds", List.of(manager));
        hr.post("/staff", evil).fails(403);

        // Çaktivizimi vlen menjëherë, edhe për sesionin e hapur.
        m.owner.put("/staff/" + m.staffId("ark"), Map.of("fullName", "ark", "username", "ark" + m.tag, "active", false, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", List.of("pos.sell"), "denied", List.of())).ok();
        cashier.get("/products").fails(401);
    }

    @Test
    void suspendedAndExpiredBusinesses() {
        Market m = new Market();
        db.exec("update businesses set paid_until = current_date - 30 where id = :b::uuid", "b", m.businessId);
        m.owner.get("/products").ok();
        m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).fails(402);
        admin().post("/admin/businesses/" + m.businessId + "/payments", Map.of("months", 1, "amount", 25)).ok();
        m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok();
        admin().put("/admin/businesses/" + m.businessId + "/status", Map.of("status", "suspended")).ok();
        m.owner.get("/products").fails(401);
    }

    @Test
    void loginLocksAfterRepeatedFailures() {
        Market m = new Market();
        for (int i = 0; i < 8; i++) new Client().post("/auth/login", Map.of("username", "own" + m.tag, "password", "gabim")).fails(401);
        new Client().post("/auth/login", Map.of("username", "own" + m.tag, "password", "fjalekalim1-ri")).fails(429);
    }

    @Test
    void oneAttackerCannotLockTheOwnerOut() {
        Market m = new Market();
        for (int i = 0; i < 9; i++) from("203.0.113.7", "own" + m.tag, "gabim-gabim");
        assertEquals(429, from("203.0.113.7", "own" + m.tag, "fjalekalim1-ri"));
        assertEquals(200, from("198.51.100.4", "own" + m.tag, "fjalekalim1-ri"));
        assertTrue(m.owner.get("/audit").ok().toString().contains("nga 203.0.113.7"));
        // Llogari të ndryshme nga e njëjta IP: kufizohet edhe vetë IP-ja, edhe për emra që nuk ekzistojnë.
        int last = 0;
        for (int i = 0; i < 41; i++) last = from("203.0.113.8", "dikush" + i, "gabim-gabim");
        assertEquals(429, last);
    }

    /** Si pas Caddy-t: IP-ja e klientit vjen me X-Forwarded-For nga një adresë e brendshme. */
    private int from(String ip, String user, String password) {
        try {
            return http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api/auth/login")).header("Content-Type", "application/json").header("X-Forwarded-For", ip)
                    .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(Map.of("username", user, "password", password)))).build(), HttpResponse.BodyHandlers.ofString()).statusCode();
        } catch (Exception e) { throw new RuntimeException(e); }
    }

    @Test
    void weakPasswordsAreRefusedAndGuessingIsLimited() {
        Market m = new Market();
        String now = "fjalekalim1-ri";
        for (String bad : List.of("12345678", "Password123", "aaaaaaaa", "own" + m.tag + "99", "ë".repeat(40), "shkurt")) m.owner.post("/auth/password", Map.of("current", now, "next", bad)).fails(400);
        for (int i = 0; i < 8; i++) m.owner.post("/auth/password", Map.of("current", "gabim-gabim", "next", "tjeter-tjeter")).fails(400);
        m.owner.post("/auth/password", Map.of("current", now, "next", "tjeter-tjeter")).fails(429);
    }

    /** Çdo endpoint, i thirrur vërtet: pa kyçje 401; me llogari pa asnjë privilegj 403; punëtori nuk hyn te Super Admin-i. */
    @Test
    void everyEndpointRefusesStrangersAndUsersWithoutPrivileges() {
        Market m = new Market();
        Client nobody = m.staff("askush", List.of()), stranger = new Client();
        int checked = 0;
        var mapping = app.getBean("requestMappingHandlerMapping", org.springframework.web.servlet.mvc.method.annotation.RequestMappingHandlerMapping.class);
        for (var e : mapping.getHandlerMethods().entrySet()) {
            Access a = e.getValue().getMethodAnnotation(Access.class);
            if (a == null || a.kind() == Access.Kind.PUBLIC) continue;
            for (var method : e.getKey().getMethodsCondition().getMethods()) for (String pattern : e.getKey().getPatternValues()) {
                String path = pattern.substring(4).replaceAll("\\{\\w+}", UUID.randomUUID().toString());
                Object body = method.name().equals("GET") || method.name().equals("DELETE") ? null : Map.of();
                assertEquals(401, stranger.call(method.name(), path, body).status(), method + " " + path);
                if (a.kind() == Access.Kind.SUPER_ADMIN || a.value().length > 0) assertEquals(403, nobody.call(method.name(), path, body).status(), method + " " + path);
                checked++;
            }
        }
        assertTrue(checked > 80, "U kontrolluan vetëm " + checked);
    }

    @Test
    void invoiceFileMustBeWhatItClaims() throws Exception {
        Market m = new Market();
        String supplier = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString(), id = UUID.randomUUID().toString();
        m.owner.post("/supply/purchases", Map.of("id", id, "storeId", m.store, "supplierId", supplier, "items", List.of(Map.of("productId", m.product, "qty", 1, "unitCost", 1)))).ok();
        assertEquals(400, upload(m.owner, id, "MZ\u0090 program"));
        assertEquals(200, upload(m.owner, id, "%PDF-1.7 fatura"));
        m.owner.get("/supply/purchases/" + id).ok();
    }

    @Test
    void manyProductsAreDeletedAtOnceAndOnlyInTheirMarket() {
        Market a = new Market(), b = new Market();
        a.owner.post("/sales", a.sale("1", "1.99", "cash", "1.99")).ok();
        var second = a.owner.post("/products", Map.of("name", "I dyti", "barcodes", List.of("999888"), "unit", "copë", "salePrice", 1, "costPrice", .5, "vatRate", 18, "minStock", 0, "quick", false)).ok().get("id").asString();
        assertEquals(0, b.owner.post("/products/delete", Map.of("ids", List.of(a.product, second))).ok().get("deleted").asInt());
        assertEquals(2, a.owner.get("/products").ok().size());
        assertEquals(2, a.owner.post("/products/delete", Map.of("ids", List.of(a.product, second, second, UUID.randomUUID()))).ok().get("deleted").asInt());
        assertEquals(0, a.owner.get("/products").ok().size());
        assertEquals(1, a.owner.get("/sales").ok().get("rows").size());
        assertEquals(400, a.owner.post("/products/delete", Map.of("ids", List.of())).status());
        // Barkodi lirohet për një produkt tjetër.
        a.owner.post("/products", Map.of("name", "I ri", "barcodes", List.of("999888"), "unit", "copë", "salePrice", 1, "costPrice", .5, "vatRate", 18, "minStock", 0, "quick", false)).ok();
    }

    @Test
    void logoIsARealSmallPictureOfThisMarketOnly() throws Exception {
        Market a = new Market(), b = new Market();
        assertTrue(a.owner.get("/auth/me").ok().get("business").get("logoHash").isNull());
        byte[] good = png(384, 220);
        assertTrue(good.length > 20_000, "provë e madhe: " + good.length);
        assertEquals(200, send(a.owner, "/settings/logo", good).statusCode());
        assertEquals(java.util.Base64.getEncoder().encodeToString(good), a.owner.get("/settings/logo").ok().get("png").asString());
        assertEquals(32, a.owner.get("/auth/me").ok().get("business").get("logoHash").asString().length());
        assertTrue(b.owner.get("/settings/logo").ok().get("png").isNull());
        for (byte[] bad : List.of("<svg onload=x>aaaaaaaaaaaaaaaaaaaaaa".getBytes(), java.util.Arrays.copyOf(good, 40), png(700, 10), new byte[200_000]))
            assertEquals(400, send(a.owner, "/settings/logo", bad).statusCode());
        assertEquals(200, a.owner.call("DELETE", "/settings/logo", null).status());
        assertTrue(a.owner.get("/settings/logo").ok().get("png").isNull());
    }

    private static byte[] png(int w, int h) throws Exception {
        var i = new java.awt.image.BufferedImage(w, h, java.awt.image.BufferedImage.TYPE_BYTE_GRAY);
        var r = new java.util.Random(1);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) i.getRaster().setSample(x, y, 0, r.nextInt(256));
        var out = new java.io.ByteArrayOutputStream();
        javax.imageio.ImageIO.write(i, "png", out);
        return out.toByteArray();
    }

    /** Fotoja lexohet vetëm për kë pranon mall; çdo gjë tjetër refuzohet pa e ngarkuar modelin. */
    @Test
    void serverReadsAnInvoicePhoto() throws Exception {
        Market m = new Market();
        byte[] photo = java.nio.file.Files.readAllBytes(java.nio.file.Path.of("../app/test/fatura/foto.jpg"));
        var r = photo(m.owner, photo);
        assertEquals(200, r.statusCode(), r.body());
        var d = json.readTree(r.body());
        assertTrue(d.get("words").size() > 40 && d.get("sure").asDouble() > .9, r.body().substring(0, 300));
        assertEquals(400, photo(m.owner, "jo foto".getBytes()).statusCode());
        assertEquals(400, photo(m.owner, java.util.Arrays.copyOf(photo, 60)).statusCode());
        var big = new java.io.ByteArrayOutputStream();
        javax.imageio.ImageIO.write(new java.awt.image.BufferedImage(9000, 40, java.awt.image.BufferedImage.TYPE_3BYTE_BGR), "jpg", big);
        assertEquals(400, photo(m.owner, big.toByteArray()).statusCode());
    }

    private HttpResponse<String> photo(Client c, byte[] b) throws Exception { return send(c, "/supply/read", b); }

    private HttpResponse<String> send(Client c, String path, byte[] b) throws Exception {
        var body = new java.io.ByteArrayOutputStream();
        body.write("--x\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".getBytes());
        body.write(b);
        body.write("\r\n--x--\r\n".getBytes());
        return http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Authorization", "Bearer " + c.token)
                .header("Content-Type", "multipart/form-data; boundary=x").POST(HttpRequest.BodyPublishers.ofByteArray(body.toByteArray())).build(), HttpResponse.BodyHandlers.ofString());
    }

    private int upload(Client c, String purchase, String content) throws Exception {
        String body = "--x\r\nContent-Disposition: form-data; name=\"file\"; filename=\"f.pdf\"\r\nContent-Type: application/pdf\r\n\r\n" + content + "\r\n--x--\r\n";
        return http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api/supply/purchases/" + purchase + "/file")).header("Authorization", "Bearer " + c.token)
                .header("Content-Type", "multipart/form-data; boundary=x").POST(HttpRequest.BodyPublishers.ofString(body, java.nio.charset.StandardCharsets.ISO_8859_1)).build(), HttpResponse.BodyHandlers.ofString()).statusCode();
    }

    @Test
    void remainingReadEndpointsAnswer() {
        Market m = new Market();
        m.owner.post("/sales", m.sale("1", "1.99", "card", "1.99")).ok();
        String s = "storeId=" + m.store;
        for (String p : List.of("/dashboard", "/dashboard?" + s, "/reports/sales?from=2026-01-01&to=2026-12-31&group=month", "/reports/sales?from=2026-12-01&to=2026-12-31&group=week", "/reports/dead-stock", "/reports/day?" + s,
                "/audit", "/stock/movements?" + s, "/supply/suggestions?" + s, "/supply/orders", "/supply/purchases", "/expenses", "/customers", "/shifts", "/pos/catalog?" + s, "/settings/stores", "/settings/open-registers", "/alerts", "/staff/names", "/staff/permissions",
                "/sales?q=qum&status=completed&method=card", "/sales?q=%231", "/categories")) m.owner.get(p).ok();
        int h = java.time.LocalTime.now(java.time.ZoneId.of("Europe/Belgrade")).getHour();
        assertEquals(1, m.owner.get("/sales?fromHour=" + h + "&toHour=" + (h + 1)).ok().get("rows").size());
        assertEquals(0, m.owner.get("/sales?fromHour=" + (h == 0 ? 5 : 0) + "&toHour=" + (h == 0 ? 6 : h)).ok().get("rows").size());
        assertEquals(1, m.owner.get("/sales?q=qum").ok().get("rows").size());
        assertEquals(1, m.owner.get("/sales?q=1").ok().get("rows").size());
    }

    @Test
    void invoiceNamesAreRemembered() {
        Market m = new Market();
        String s = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString();
        var in = Map.of("supplierId", s, "rows", List.of(Map.of("name", "coca cola 1p5l", "productId", m.product, "factor", 6, "code", "K-7")));
        m.owner.post("/supply/names", in).ok();
        m.owner.post("/supply/names", in).ok();
        var l = m.owner.get("/supply/names?supplierId=" + s).ok();
        assertEquals(1, l.size());
        assertEquals(6, l.get(0).get("factor").decimalValue().intValue());
        Market other = new Market();
        other.owner.post("/supply/names", in).fails(404);
        assertEquals(0, other.owner.get("/supply/names?supplierId=" + s).ok().size());
        m.owner.post("/supply/names", Map.of("supplierId", s, "rows", List.of(Map.of("name", "x", "productId", other.product, "factor", 1)))).fails(400);
        m.owner.post("/supply/names", Map.of("supplierId", s, "rows", List.of(Map.of("name", "x", "productId", m.product, "factor", 0)))).fails(400);
    }

    /** Pa server: çmimi më i vonshëm vlen edhe kur arrin i pari, produkti i ri ruan numrin e vet edhe kur barkodi është zënë. */
    @Test
    void lateProductsAndPrices() {
        Market m = new Market();
        java.util.function.Function<String, JsonNode> product = id -> { for (var p : m.owner.get("/products?storeId=" + m.store).ok()) if (p.get("id").asString().equals(id)) return p; return null; };
        java.time.Instant now = java.time.Instant.now();
        m.owner.queued(UUID.randomUUID().toString(), now.minusSeconds(60).toString(), "/products/" + m.product + "/price", Map.of("salePrice", "2.50")).ok();
        assertTrue(m.owner.queued(UUID.randomUUID().toString(), now.minusSeconds(3600).toString(), "/products/" + m.product + "/price", Map.of("salePrice", "2.10")).ok().get("kept").asBoolean());
        eq("2.50", product.apply(m.product).get("salePrice").decimalValue());
        m.owner.put("/products/" + m.product + "/price", Map.of("salePrice", "2.70")).ok();
        m.owner.queued(UUID.randomUUID().toString(), now.minusSeconds(30).toString(), "/products/" + m.product + "/price", Map.of("salePrice", "1.00")).ok();
        eq("2.70", product.apply(m.product).get("salePrice").decimalValue());

        UUID a = UUID.randomUUID(), b = UUID.randomUUID(), c = UUID.randomUUID();
        var in = new HashMap<String, Object>(Map.of("id", a, "name", "Ajkë", "unit", "copë", "salePrice", 1, "vatRate", 8, "barcodes", List.of("777"), "storeId", m.store, "initialStock", 3));
        m.owner.queued(a.toString(), now.minusSeconds(50).toString(), "/products", in).ok();
        m.owner.queued(a.toString(), now.minusSeconds(50).toString(), "/products", in).ok();
        in.put("id", b);
        in.put("name", "Ajkë tjetër");
        assertEquals(b.toString(), m.owner.queued(b.toString(), now.minusSeconds(40).toString(), "/products", in).ok().get("id").asString());
        assertEquals(1, product.apply(a.toString()).get("barcodes").size());
        assertEquals(0, product.apply(b.toString()).get("barcodes").size());
        eq("3", product.apply(b.toString()).get("qty").decimalValue());
        in.put("id", UUID.randomUUID());
        m.owner.post("/products", in).fails(409);
        assertEquals(c.toString(), m.owner.queued(c.toString(), now.minusSeconds(40).toString(), "/customers", Map.of("id", c, "name", "Agim", "openingDebt", 5)).ok().get("id").asString());
        in.keySet().removeAll(Set.of("storeId", "initialStock"));
        new Market().owner.post("/products", in).ok();
    }

    /** «Kërkon vëmendje» te kryefaqja: çka është porositur nuk kërkohet dy herë; pagesa me vonesë ka distributorin. */
    @Test
    void homeShowsWhatWaits() {
        Market m = new Market();
        String oil = m.owner.post("/products", Map.of("name", "Vaj", "unit", "copë", "salePrice", 2, "costPrice", 1, "vatRate", 18, "minStock", 10, "storeId", m.store, "initialStock", 4)).ok().get("id").asString();
        String supplier = m.owner.post("/supply/suppliers", Map.of("name", "Distributori")).ok().get("id").asString();
        assertTrue(m.owner.get("/supply/last/" + oil).ok().isEmpty());
        var home = m.owner.get("/dashboard").ok();
        assertEquals("[\"Vaj\"]", home.get("toOrder").get("names").toString());
        assertEquals(1, home.get("toOrder").get("count").asInt());
        assertTrue(home.get("late").isEmpty());
        // Një produkt i vetëm, edhe kur nuk ka nevojë për porosi.
        assertEquals(1, m.owner.get("/supply/suggestions?storeId=" + m.store + "&productId=" + m.product).ok().size());
        assertEquals(1, m.owner.get("/supply/suggestions?storeId=" + m.store).ok().size());
        String order = m.owner.post("/supply/orders", Map.of("storeId", m.store, "supplierId", supplier, "items", List.of(Map.of("productId", oil, "qty", 7, "unitCost", 1)))).ok().get("id").asString();
        assertEquals(0, m.owner.get("/dashboard").ok().get("toOrder").get("count").asInt());
        assertEquals(1, m.owner.get("/dashboard").ok().get("lowStock").size());
        m.owner.post("/supply/orders/" + order + "/cancel", null).ok();
        assertEquals(1, m.owner.get("/dashboard").ok().get("toOrder").get("count").asInt());
        LocalDate day = LocalDate.now().minusDays(20);
        m.owner.post("/supply/purchases", Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "supplierId", supplier, "invoiceDate", day.toString(), "dueDate", day.plusDays(5).toString(),
                "items", List.of(Map.of("productId", oil, "qty", 10, "unitCost", "1.25")))).ok();
        home = m.owner.get("/dashboard").ok();
        assertEquals(supplier, home.get("late").get(0).get("id").asString());
        eq("12.50", home.get("late").get(0).get("amount").decimalValue());
        var last = m.owner.get("/supply/last/" + oil).ok();
        eq("1.25", last.get("unitCost").decimalValue());
        assertEquals("Distributori", last.get("supplier").asString());
        // Arkëtari nuk e sheh as blerjen, as borxhet; marketi tjetër nuk sheh asgjë.
        Client till = m.staff("arka", List.of("pos.sell"));
        till.get("/supply/last/" + oil).fails(403);
        assertFalse(till.get("/dashboard").ok().has("late"));
        assertFalse(till.get("/dashboard").ok().has("toOrder"));
        assertTrue(new Market().owner.get("/supply/last/" + oil).ok().isEmpty());
        assertTrue(m.owner.get("/reports/sales?from=" + day + "&to=" + LocalDate.now()).ok().has("allTime"));
    }

    @Test
    void stockReasonIsOptional() {
        Market m = new Market();
        var body = new HashMap<String, Object>(Map.of("storeId", m.store, "productId", m.product, "type", "adjust", "qty", 1));
        m.owner.post("/stock/adjust", body).ok();
        body.put("note", "   ");
        m.owner.post("/stock/adjust", body).ok();
        body.put("note", " U gris ");
        body.put("type", "waste");
        m.owner.post("/stock/adjust", body).ok();
        eq("11", m.stock());
        var notes = new ArrayList<String>();
        for (var x : m.owner.get("/stock/movements?storeId=" + m.store).ok()) if (!x.get("type").asString().equals("initial")) notes.add(x.get("note").isNull() ? "-" : x.get("note").asString());
        assertEquals(List.of("U gris", "-", "-"), notes);
        body.put("note", "x".repeat(301));
        assertEquals(400, m.owner.post("/stock/adjust", body).status());
    }

    /** Numërimi e përfshin çka u shit para tij: shitja e vjetër që arrin pas numërimit nuk e zbret mallin edhe një herë. */
    @Test
    void countingIncludesSalesThatArriveLater() {
        Market m = new Market();
        java.time.Instant now = java.time.Instant.now();
        java.util.function.BiConsumer<String, Integer> sell = (q, ago) -> {
            var s = m.sale(q, "1.99", "cash", new BigDecimal("1.99").multiply(new BigDecimal(q)).toString());
            s.put("offline", true);
            s.put("soldAt", now.minusSeconds(ago).toString());
            m.owner.post("/sales", s).ok();
        };
        // 10 në stok; 2 u shitën para 10 minutash te një arkë pa server. Tani u numëruan 8.
        m.owner.post("/stock/inventory", Map.of("storeId", m.store, "items", List.of(Map.of("productId", m.product, "counted", 8)))).ok();
        eq("8", m.stock());
        sell.accept("2", 600);
        eq("8", m.stock());
        m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok();
        eq("7", m.stock());
        m.owner.queued(UUID.randomUUID().toString(), now.minusSeconds(700).toString(), "/stock/adjust", Map.of("storeId", m.store, "productId", m.product, "type", "waste", "qty", -1, "note", "x")).ok();
        eq("7", m.stock());
        // Një numërim i vjetër që arrin pas të riut nuk e zëvendëson.
        m.owner.queued(UUID.randomUUID().toString(), now.minusSeconds(650).toString(), "/stock/inventory", Map.of("storeId", m.store, "items", List.of(Map.of("productId", m.product, "counted", 40)))).ok();
        eq("7", m.stock());
        var sum = BigDecimal.ZERO;
        for (var x : m.owner.get("/stock/movements?storeId=" + m.store).ok()) if (x.has("qty")) sum = sum.add(x.get("qty").decimalValue());
        eq("7", sum);
    }

    @Test
    void devicesFindEachOther() {
        Market m = new Market();
        String a = UUID.randomUUID().toString(), b = UUID.randomUUID().toString(), secret = Base64.getEncoder().encodeToString(new byte[32]);
        m.owner.put("/devices/" + a, Map.of("name", "Arka 1", "secret", secret)).ok();
        m.owner.put("/devices/" + b, Map.of("name", "Arka 2", "secret", secret)).ok();
        var one = m.owner.post("/lan", Map.of("deviceId", a, "addresses", List.of("192.168.1.5"), "port", 47800)).ok();
        var two = m.owner.post("/lan", Map.of("deviceId", b, "addresses", List.of("192.168.1.6"), "port", 47800)).ok();
        assertEquals(one.get("key").asString(), two.get("key").asString());
        assertEquals("Arka 1", two.get("peers").get(0).get("name").asString());
        assertEquals("192.168.1.5", two.get("peers").get(0).get("addresses").get(0).asString());
        assertFalse(two.toString().contains(secret), "çelësi i pajisjes nuk jepet");
        Market other = new Market();
        var far = other.owner.post("/lan", Map.of("deviceId", a, "addresses", List.of("10.0.0.1"), "port", 47800)).ok();
        assertNotEquals(one.get("key").asString(), far.get("key").asString());
        assertEquals(0, far.get("peers").size());
        m.owner.post("/lan", Map.of("deviceId", a, "addresses", List.of("shembull.com"), "port", 47800)).fails(400);

        String key = UUID.randomUUID().toString(), sale = m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok().get("id").asString();
        var known = m.owner.post("/lan/known", Map.of("ids", List.of(key, sale))).ok();
        assertEquals(1, known.size());
        assertEquals(0, other.owner.post("/lan/known", Map.of("ids", List.of(sale))).ok().size());
    }

    @Test
    void addressesKnowTheLocalNetwork() {
        var a = new com.marketetos.core.AddressController("market.shembull.com", "192.168.1.10", "", "");
        assertEquals("market.shembull.com", a.addresses().get("public"));
        assertNull(a.addresses().get("local"), "pa certifikatën nuk jepet");
        assertNull(new com.marketetos.core.AddressController("192.168.1.10", "", "", "").addresses().get("public"));
        assertEquals("pc.ts.net", new com.marketetos.core.AddressController("localhost", "10.0.0.5", "https://pc.ts.net/", "").addresses().get("public"));
        assertEquals("10.shembull.com", new com.marketetos.core.AddressController("10.shembull.com", "", "", "").addresses().get("public"));
        new Market().owner.get("/addresses").ok();
    }

    /** Importi: njohja e produktit, stoku sipas zgjedhjes, dhe kthimi mbrapsht që nuk prek atë që ndryshoi ndërkohë. */
    @Test
    void importsMatchAndUndo() {
        Market m = new Market();
        String q = "/products?storeId=" + m.store;
        java.util.function.BiFunction<String, String, JsonNode> find = (key, v) -> { for (var p : m.owner.get(q).ok()) if (p.get(key).asString().equals(v)) return p; return null; };
        String bread = m.owner.post("/products", Map.of("name", "Bukë", "unit", "copë", "salePrice", 1, "costPrice", "0.5", "vatRate", 8, "storeId", m.store, "initialStock", 10)).ok().get("id").asString();
        var in = Map.of("storeId", m.store, "stock", "new", "rows", List.of(
                Map.of("productId", bread, "barcodes", List.of("777"), "salePrice", "1.20", "stock", 99),
                Map.of("name", "Kos", "barcodes", List.of("888", "889"), "salePrice", "0.90", "costPrice", "0.60", "stock", 7, "category", "Bulmet"),
                Map.of("name", "Ajkë", "salePrice", "1.50", "stock", 3)));
        var r = m.owner.post("/products/import", in).ok();
        assertEquals(2, r.get("created").asInt());
        eq("1.20", find.apply("name", "Bukë").get("salePrice").decimalValue());
        eq("10", find.apply("name", "Bukë").get("qty").decimalValue());
        eq("7", find.apply("name", "Kos").get("qty").decimalValue());
        String kos = find.apply("name", "Kos").get("id").asString();
        // Barkodi i një produkti tjetër, produkt i njëjtë dy herë, produkt i panjohur: asgjë nuk hyn.
        for (var rows : List.of(List.of(Map.of("productId", bread, "barcodes", List.of("888"), "salePrice", 1)), List.of(Map.of("productId", bread, "salePrice", 1), Map.of("barcodes", List.of("777"), "salePrice", 2)),
                List.of(Map.of("productId", UUID.randomUUID().toString(), "salePrice", 1)), List.of(Map.of("name", "Pa çmim")), List.of(Map.of("barcodes", List.of("5"), "salePrice", 1))))
            m.owner.post("/products/import", Map.of("storeId", m.store, "rows", rows)).fails(400);
        // Pas importit: çmimi i bukës ndryshon përsëri, kosi merr mall.
        m.owner.put("/products/" + bread + "/price", Map.of("salePrice", "1.30")).ok();
        m.owner.post("/stock/adjust", Map.of("storeId", m.store, "productId", kos, "type", "adjust", "qty", 1, "note", "x")).ok();
        String id = r.get("id").asString();
        new Market().owner.post("/products/import/" + id + "/undo", Map.of()).fails(404);
        var u = m.owner.post("/products/import/" + id + "/undo", Map.of()).ok();
        assertEquals("1/1/1", u.get("removed").asInt() + "/" + u.get("restored").asInt() + "/" + u.get("kept").asInt());
        eq("1.30", find.apply("name", "Bukë").get("salePrice").decimalValue());
        assertEquals(0, find.apply("name", "Bukë").get("barcodes").size());
        eq("8", find.apply("name", "Kos").get("qty").decimalValue());
        assertNull(find.apply("name", "Ajkë"));
        m.owner.post("/products/import/" + id + "/undo", Map.of()).fails(409);
        assertFalse(m.owner.get("/products/import").ok().get(0).get("canUndo").asBoolean());
    }

    @Test
    void importTransferInventoryAndOrders() {
        Market m = new Market();
        var row = Map.of("name", "Oriz", "barcode", "111", "category", "Ushqimore", "salePrice", "1.80", "costPrice", "1.20", "stock", 5);
        assertEquals(1, m.owner.post("/products/import", Map.of("storeId", m.store, "rows", List.of(row))).ok().get("created").asInt());
        assertEquals(1, m.owner.post("/products/import", Map.of("storeId", m.store, "rows", List.of(row))).ok().get("updated").asInt());
        m.owner.post("/products/import", Map.of("storeId", m.store, "rows", List.of(row, row))).fails(400);
        String two = m.owner.post("/settings/stores", Map.of("name", "Pika 2", "active", true)).ok().get("id").asString();
        m.owner.post("/stock/transfer", Map.of("fromStoreId", m.store, "toStoreId", two, "items", List.of(Map.of("productId", m.product, "qty", 4)))).ok();
        m.owner.post("/stock/transfer", Map.of("fromStoreId", m.store, "toStoreId", two, "items", List.of(Map.of("productId", m.product, "qty", 40)))).fails(400);
        eq("6", m.stock());
        assertEquals(1, m.owner.post("/stock/inventory", Map.of("storeId", m.store, "items", List.of(Map.of("productId", m.product, "counted", 5)))).ok().get("changed").asInt());
        eq("5", m.stock());
        String s = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString();
        String o = m.owner.post("/supply/orders", Map.of("storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 10, "unitCost", 1)))).ok().get("id").asString();
        var receipt = new HashMap<String, Object>(Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "supplierId", s, "orderId", o, "items", List.of(Map.of("productId", m.product, "qty", 10, "unitCost", 1))));
        m.owner.post("/supply/purchases", receipt).ok();
        assertEquals("received", m.owner.get("/supply/orders/" + o).ok().get("status").asString());
        receipt.put("id", UUID.randomUUID().toString());
        m.owner.post("/supply/purchases", receipt).fails(409);
        eq("15", m.stock());
    }

    private static String today() { return java.time.LocalDate.now(java.time.ZoneId.of("Europe/Belgrade")).toString(); }

    /** Njëqind shitje të rastit me kthime, anulime, zbritje dhe norma të ndryshme: çdo raport duhet të japë të njëjtat shuma, në cent. */
    @Test
    void everyReportAddsUpToTheCent() {
        Market m = new Market();
        var rnd = new Random(42);
        var products = new ArrayList<String>();
        var rates = List.of(18, 8, 0);
        for (int i = 0; i < 9; i++) products.add(m.owner.post("/products", Map.of("name", "P" + i, "unit", "kg", "salePrice", "0." + (37 + i * 7), "costPrice", "0." + (21 + i * 3) + "37", "vatRate", rates.get(i % 3), "storeId", m.store, "initialStock", 1000)).ok().get("id").asString());
        BigDecimal revenue = BigDecimal.ZERO, vat = BigDecimal.ZERO, cash = new BigDecimal("50.00");
        for (int n = 0; n < 100; n++) {
            var items = new ArrayList<Map<String, Object>>();
            BigDecimal total = BigDecimal.ZERO;
            var byRate = new HashMap<Integer, BigDecimal>();
            for (int k = 1 + rnd.nextInt(5); k > 0; k--) {
                int p = rnd.nextInt(9);
                BigDecimal q = BigDecimal.valueOf(1 + rnd.nextInt(2500), 3), price = new BigDecimal("0." + (37 + p * 7)), gross = q.multiply(price).setScale(2, java.math.RoundingMode.HALF_UP);
                if (gross.signum() == 0) continue;
                BigDecimal discount = rnd.nextInt(4) == 0 ? gross.divide(BigDecimal.TEN, 2, java.math.RoundingMode.DOWN) : BigDecimal.ZERO, line = gross.subtract(discount);
                items.add(Map.of("productId", products.get(p), "qty", q, "unitPrice", price, "discount", discount));
                total = total.add(line);
                byRate.merge(rates.get(p % 3), line, BigDecimal::add);
            }
            if (items.isEmpty()) continue;
            String id = UUID.randomUUID().toString(), method = rnd.nextInt(3) == 0 ? "card" : "cash";
            m.owner.post("/sales", Map.of("id", id, "registerId", m.register, "shiftId", m.shift, "items", items, "payments", List.of(Map.of("method", method, "amount", total)))).ok();
            var sale = m.owner.get("/sales/" + id).ok();
            BigDecimal saleVat = BigDecimal.ZERO, sumLines = BigDecimal.ZERO;
            for (var e : byRate.entrySet()) saleVat = saleVat.add(e.getValue().multiply(BigDecimal.valueOf(e.getKey())).divide(BigDecimal.valueOf(100 + e.getKey()), 2, java.math.RoundingMode.HALF_UP));
            for (JsonNode i : sale.get("items")) sumLines = sumLines.add(i.get("vat").decimalValue());
            eq(saleVat.toPlainString(), sale.get("vatTotal").decimalValue());
            eq(saleVat.toPlainString(), sumLines);
            int fate = rnd.nextInt(8);
            if (fate == 0) {
                m.owner.post("/sales/" + id + "/void", Map.of("reason", "x")).ok();
                continue;
            }
            revenue = revenue.add(total);
            vat = vat.add(saleVat);
            if (method.equals("cash")) cash = cash.add(total);
            if (fate < 3) { // i njëjti rresht kthehet në dy pjesë
                JsonNode i = sale.get("items").get(0);
                BigDecimal q = i.get("qty").decimalValue(), half = q.divide(BigDecimal.valueOf(2), 3, java.math.RoundingMode.DOWN);
                BigDecimal back = BigDecimal.ZERO;
                for (BigDecimal part : List.of(half, q.subtract(half))) {
                    if (part.signum() == 0) continue;
                    var r = m.owner.post("/sales/" + id + "/return", Map.of("id", UUID.randomUUID().toString(), "registerId", m.register, "reason", "x", "method", "cash", "restock", rnd.nextBoolean(), "items", List.of(Map.of("saleItemId", i.get("id").asString(), "qty", part))));
                    if (r.status() == 200) back = back.add(r.body().get("total").decimalValue());
                }
                if (back.compareTo(i.get("total").decimalValue()) == 0) vat = vat.subtract(i.get("vat").decimalValue());
                else vat = null;
                assertNotNull(vat, "kthimi i plotë duhet të japë totalin e rreshtit");
                revenue = revenue.subtract(back);
                cash = cash.subtract(back);
            }
        }
        m.owner.post("/stock/adjust", Map.of("storeId", m.store, "productId", products.get(1), "type", "waste", "qty", "1.337", "note", "x")).ok();
        m.owner.post("/expenses", Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "category", "Rryma", "amount", "3.33", "method", "bank")).ok();
        String q = "from=" + today() + "&to=" + today();
        var f = m.owner.get("/reports/finance?" + q).ok();
        eq(revenue.toPlainString(), f.get("revenue").decimalValue());
        eq(vat.toPlainString(), f.get("vat").decimalValue());
        eq(revenue.subtract(vat).toPlainString(), f.get("netRevenue").decimalValue());
        eq(f.get("netRevenue").decimalValue().subtract(f.get("cost").decimalValue()).toPlainString(), f.get("profit").decimalValue());
        eq(f.get("profit").decimalValue().subtract(new BigDecimal("3.33")).subtract(f.get("losses").decimalValue()).toPlainString(), f.get("netProfit").decimalValue());
        eq(cash.toPlainString(), m.expected());

        var r = m.owner.get("/reports/sales?" + q + "&group=year").ok();
        for (String part : List.of("series", "products", "categories", "cashiers")) {
            if (r.get(part) == null) continue;
            BigDecimal sum = BigDecimal.ZERO, profit = BigDecimal.ZERO;
            for (JsonNode x : r.get(part)) { sum = sum.add(x.get("revenue").decimalValue()); if (x.get("profit") != null) profit = profit.add(x.get("profit").decimalValue()); }
            if (part.equals("cashiers")) continue;
            eq(revenue.toPlainString(), sum);
            eq(f.get("profit").decimalValue().toPlainString(), profit);
        }
        int y = java.time.LocalDate.parse(today()).getYear();
        var total = m.owner.get("/reports/year?year=" + y).ok().get("total");
        for (String k : List.of("revenue", "vat", "netRevenue", "cost", "profit", "losses", "netProfit")) eq(f.get(k).decimalValue().toPlainString(), total.get(k).decimalValue());
        eq("3.33", total.get("expenses").decimalValue());
        eq(revenue.toPlainString(), m.owner.get("/reports/year?year=" + (y + 1)).ok().get("total").get("lastRevenue").decimalValue());
        eq(f.get("netProfit").decimalValue().toPlainString(), m.owner.get("/reports/year?year=" + (y + 1)).ok().get("total").get("lastNetProfit").decimalValue());
    }

    @Test
    void accountantFileIsAReadableWorkbook() throws Exception {
        Market m = new Market();
        m.owner.post("/sales", m.sale("2", "1.99", "cash", "3.98")).ok();
        var r = http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api/reports/accountant?from=" + today() + "&to=" + today())).header("Authorization", "Bearer " + m.owner.token).build(), HttpResponse.BodyHandlers.ofByteArray());
        assertEquals(200, r.statusCode());
        var names = new HashMap<String, String>();
        try (var zip = new java.util.zip.ZipInputStream(new java.io.ByteArrayInputStream(r.body()))) {
            for (var e = zip.getNextEntry(); e != null; e = zip.getNextEntry()) {
                var bytes = zip.readAllBytes();
                javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(new java.io.ByteArrayInputStream(bytes));
                names.put(e.getName(), new String(bytes, java.nio.charset.StandardCharsets.UTF_8));
            }
        }
        assertEquals(11, names.size());
        assertTrue(names.get("xl/worksheets/sheet1.xml").contains("<v>3.98</v>"));
        assertTrue(names.get("xl/worksheets/sheet1.xml").contains("<v>0.61</v>"));
    }

    /** Përgjigjja humbi rrugës dhe pajisja e dërgon përsëri: asgjë nuk numërohet dy herë. */
    @Test
    void repeatedActionsCountOnce() {
        Market m = new Market();
        String two = m.owner.post("/settings/stores", Map.of("name", "Pika 2", "active", true)).ok().get("id").asString();
        String s = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString();
        var actions = new LinkedHashMap<String, Object>();
        actions.put("/stock/adjust", Map.of("storeId", m.store, "productId", m.product, "type", "waste", "qty", 1, "note", "x"));
        actions.put("/stock/transfer", Map.of("fromStoreId", m.store, "toStoreId", two, "items", List.of(Map.of("productId", m.product, "qty", 2))));
        actions.put("/shifts/" + m.shift + "/cash", Map.of("type", "out", "amount", 20, "note", "x"));
        actions.put("/supply/orders", Map.of("storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 10, "unitCost", 1))));
        actions.put("/customers", Map.of("name", "Agimi", "openingDebt", 5));
        actions.put("/shifts/" + m.shift + "/close", Map.of("countedCash", 30));
        actions.forEach((path, body) -> {
            String key = UUID.randomUUID().toString();
            var first = m.owner.queued(key, null, path, body).ok();
            assertEquals(first, m.owner.queued(key, null, path, body).ok(), path);
        });
        eq("7", m.stock());
        eq("30.00", m.expected());
        assertEquals(1, m.owner.get("/supply/orders").ok().size());
        assertEquals(1, m.owner.get("/customers").ok().size());
        // Çelësi i një veprimi nuk vlen për tjetrin; veprimi i dështuar mund të provohet përsëri me të njëjtin çelës.
        String key = UUID.randomUUID().toString();
        m.owner.queued(key, null, "/stock/transfer", Map.of("fromStoreId", m.store, "toStoreId", two, "items", List.of(Map.of("productId", m.product, "qty", 900)))).fails(400);
        m.owner.queued(key, null, "/stock/transfer", Map.of("fromStoreId", m.store, "toStoreId", two, "items", List.of(Map.of("productId", m.product, "qty", 1)))).ok();
        m.owner.queued(key, null, "/stock/adjust", actions.get("/stock/adjust")).fails(409);
        eq("6", m.stock());
        // Çelësat e një marketi nuk shihen nga tjetri.
        Market other = new Market();
        other.owner.queued(key, null, "/customers", Map.of("name", "B")).ok();

        var pay = Map.of("plan", "standard", "amount", 20, "months", 1, "method", "bank");
        Client admin = admin();
        String k = UUID.randomUUID().toString();
        var a = admin.queued(k, null, "/admin/businesses/" + m.businessId + "/payments", pay);
        if (a.status() == 200) assertEquals(a.body(), admin.queued(k, null, "/admin/businesses/" + m.businessId + "/payments", pay).ok());
        else fail(String.valueOf(a.body()));
    }

    @Test
    void lateActionsKeepTheTimeTheyHappened() {
        Market m = new Market();
        String at = java.time.Instant.now().minusSeconds(3600).toString();
        // Numërimi u bë para një ore me 10 copë; ndërkohë janë shitur 2. Stoku i vërtetë është 9 - 2.
        m.owner.post("/sales", m.sale("2", "1.99", "cash", "3.98")).ok();
        m.owner.queued(UUID.randomUUID().toString(), at, "/stock/inventory", Map.of("storeId", m.store, "items", List.of(Map.of("productId", m.product, "counted", 9)))).ok();
        String moved = m.owner.get("/stock/movements?storeId=" + m.store + "&from=" + java.time.LocalDate.parse(today()).minusDays(1)).ok().toString();
        eq("17", m.stock()); // stoku fillestar u fut pas kohës së numërimit, prandaj llogaritet si lëvizje e mëvonshme
        assertTrue(moved.contains(at.substring(0, 16)), moved);
        assertTrue(m.owner.get("/audit").ok().toString().contains("pa internet"));
        String shift = UUID.randomUUID().toString();
        assertEquals(m.shift, m.owner.post("/shifts/open", Map.of("id", shift, "registerId", m.register, "openingFloat", 50, "join", true)).ok().get("id").asString());
        m.owner.post("/shifts/open", Map.of("id", shift, "registerId", m.register, "openingFloat", 50)).fails(409);
    }

    @Test
    void twoStepSignIn() {
        Market m = new Market();
        m.owner.post("/auth/two-step/start", Map.of("password", "gabim-gabim")).fails(400);
        String secret = m.owner.post("/auth/two-step/start", Map.of("password", "fjalekalim1-ri")).ok().get("secret").asString();
        long step = System.currentTimeMillis() / 30_000;
        m.owner.post("/auth/two-step/confirm", Map.of("code", "000000".equals(com.marketetos.auth.Totp.code(secret, step)) ? "111111" : "000000")).fails(400);
        var spare = m.owner.post("/auth/two-step/confirm", Map.of("code", com.marketetos.auth.Totp.code(secret, step))).ok().get("codes");
        assertEquals(10, spare.size());
        assertTrue(m.owner.get("/auth/me").ok().toString().contains("\"twoStep\":true"));

        var login = new HashMap<String, Object>(Map.of("username", "own" + m.tag, "password", "fjalekalim1-ri"));
        Client c = new Client();
        assertEquals("code_required", c.post("/auth/login", login).fails(401).body().get("code").asString());
        login.put("code", com.marketetos.auth.Totp.code(secret, step));
        assertEquals("bad_code", c.post("/auth/login", login).fails(401).body().get("code").asString(), "i njëjti kod nuk vlen dy herë");
        login.put("code", com.marketetos.auth.Totp.code(secret, step + 1));
        c.post("/auth/login", login).ok();
        login.put("code", spare.get(0).asString().toLowerCase());
        c.post("/auth/login", login).ok();
        c.post("/auth/login", login).fails(401);
        // Fjalëkalimi i gabuar nuk e zbulon që ka hap të dytë.
        assertNotEquals("code_required", c.post("/auth/login", Map.of("username", "own" + m.tag, "password", "gabim-gabim")).fails(401).body().get("code").asString());
        m.owner.post("/auth/two-step/off", Map.of("password", "fjalekalim1-ri", "code", spare.get(1).asString())).ok();
        c.post("/auth/login", Map.of("username", "own" + m.tag, "password", "fjalekalim1-ri")).ok();
    }

    /** Shërbim email-i për prova: pranon gjithçka dhe mban mend letrat. */
    static class Post implements AutoCloseable {
        final java.net.ServerSocket s;
        final java.util.concurrent.LinkedBlockingQueue<String> box = new java.util.concurrent.LinkedBlockingQueue<>();
        Post() throws Exception {
            s = new java.net.ServerSocket(0, 50, java.net.InetAddress.getLoopbackAddress());
            Thread.startVirtualThread(() -> { try { while (true) { var c = s.accept(); Thread.startVirtualThread(() -> talk(c)); } } catch (Exception e) { /* u mbyll */ } });
        }
        private void talk(java.net.Socket c) {
            try (c; var in = new java.io.BufferedReader(new java.io.InputStreamReader(c.getInputStream(), java.nio.charset.StandardCharsets.UTF_8)); var out = c.getOutputStream()) {
                java.util.function.Consumer<String> say = x -> { try { out.write((x + "\r\n").getBytes()); out.flush(); } catch (Exception e) { throw new RuntimeException(e); } };
                say.accept("220 prova");
                String l;
                while ((l = in.readLine()) != null) {
                    String u = l.toUpperCase();
                    if (u.startsWith("EHLO")) { say.accept("250-prova"); say.accept("250 AUTH PLAIN"); }
                    else if (u.startsWith("AUTH")) say.accept(new String(Base64.getDecoder().decode(l.split(" ")[2])).endsWith("\0sekret") ? "235 ok" : "535 jo");
                    else if (u.startsWith("DATA")) {
                        say.accept("354 fol");
                        var b = new StringBuilder();
                        while (!(l = in.readLine()).equals(".")) b.append(l).append('\n');
                        box.add(b.toString());
                        say.accept("250 ok");
                    } else if (u.startsWith("QUIT")) { say.accept("221 mirupafshim"); return; }
                    else say.accept("250 ok");
                }
            } catch (Exception e) { /* lidhja ra */ }
        }
        /** Letra e radhës për këtë adresë, e çkoduar. */
        String letter(String to) throws Exception {
            for (String raw; (raw = box.poll(8, java.util.concurrent.TimeUnit.SECONDS)) != null; ) {
                var m = new jakarta.mail.internet.MimeMessage(null, new java.io.ByteArrayInputStream(raw.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
                if (m.getAllRecipients()[0].toString().equals(to)) return m.getSubject() + "\n" + m.getContent();
            }
            throw new AssertionError("Asnjë letër për " + to);
        }
        String code(String to) throws Exception {
            for (int i = 0; i < 9; i++) { var m = java.util.regex.Pattern.compile("është: (\\d{6})").matcher(letter(to)); if (m.find()) return m.group(1); }
            throw new AssertionError();
        }
        @Override public void close() throws Exception { from = null; s.close(); }
    }

    private Post post() throws Exception {
        from = "203.0." + (1 + (int) (Math.random() * 250)) + "." + (1 + (int) (Math.random() * 250));
        Post p = new Post();
        admin().put("/admin/mail", mailBody(p, "sekret")).ok();
        return p;
    }
    private static Map<String, Object> mailBody(Post p, String secret) {
        return Map.of("host", "127.0.0.1", "port", p.s.getLocalPort(), "security", "none", "username", "dergues", "secret", secret, "sender", "noreply@prova.test", "password", "admin-test-1");
    }
    private static String wrong(String code) { return code.equals("123456") ? "654321" : "123456"; }

    /** Lidh email-in dhe telefonin e pronarit; kthen çelësin e telefonit dhe kodet rezervë. */
    record Phone(String secret, List<String> spare) {}
    private Phone secure(Market m, Post p, String mail) throws Exception {
        String t = m.owner.post("/auth/email", Map.of("password", "fjalekalim1-ri", "email", mail)).ok().get("ticket").asString();
        assertTrue(m.owner.get("/auth/me").ok().get("email").isNull(), "pa kod email-i nuk ruhet");
        String c = p.code(mail);
        m.owner.post("/auth/email/confirm", Map.of("ticket", t, "code", wrong(c))).fails(400);
        m.owner.post("/auth/email/confirm", Map.of("ticket", t, "code", c)).ok();
        assertEquals(mail, m.owner.get("/auth/me").ok().get("email").asString());
        String secret = m.owner.post("/auth/two-step/start", Map.of("password", "fjalekalim1-ri")).ok().get("secret").asString();
        var spare = new ArrayList<String>();
        m.owner.post("/auth/two-step/confirm", Map.of("code", code(secret, -1))).ok().get("codes").forEach(x -> spare.add(x.asString()));
        return new Phone(secret, spare);
    }

    @Test
    void theMailServiceIsCheckedBeforeItIsSaved() throws Exception {
        try (Post p = post()) {
            assertTrue(admin().put("/admin/mail", mailBody(p, "gabim")).fails(400).body().toString().contains("nuk e pranoi"));
            var b = new HashMap<>(mailBody(p, "sekret"));
            b.put("password", "gabim-gabim");
            admin().put("/admin/mail", b).fails(400);
            b = new HashMap<>(mailBody(p, ""));
            admin().put("/admin/mail", b).ok(); // fjalëkalimi i ruajtur mbetet
            try (Post other = new Post()) {
                b.put("port", other.s.getLocalPort());
                admin().put("/admin/mail", b).fails(400); // por nuk i jepet një serveri tjetër
            }
            b = new HashMap<>(mailBody(p, "sekret"));
            b.put("host", "8.8.8.8");
            admin().put("/admin/mail", b).fails(400); // pa enkriptim vetëm brenda rrjetit
            assertFalse(admin().get("/admin/mail").ok().toString().contains("sekret"));
            Market m = new Market();
            m.owner.get("/admin/mail").fails(403);
            m.owner.put("/admin/mail", mailBody(p, "sekret")).fails(403);
            m.owner.post("/auth/email", Map.of("password", "fjalekalim1-ri", "email", "a@b.test\r\nBcc: x@y.test")).fails(400);
            m.staff("mail", List.of("pos.sell")).post("/auth/email", Map.of("password", "fjalekalim1-ri", "email", "a@b.test")).fails(403);
        }
    }

    @Test
    void theOwnerResetsThePasswordOnlyWithTwoDifferentWays() throws Exception {
        try (Post p = post()) {
            Market m = new Market();
            String user = "own" + m.tag, mail = m.tag + "@prova.test";
            Phone phone = secure(m, p, mail);
            Client x = new Client();

            // Vetëm email-i nuk mjafton, dhe nuk vlen as dy herë.
            String t = x.post("/auth/reset/start", Map.of("username", user)).ok().get("ticket").asString();
            x.post("/auth/reset/email", Map.of("ticket", t)).ok();
            String c = p.code(mail);
            x.post("/auth/reset/prove", Map.of("ticket", t, "way", "email", "code", wrong(c))).fails(400);
            x.post("/auth/reset/finish", Map.of("ticket", t, "password", "dielli mbi mal")).fails(403);
            assertFalse(x.post("/auth/reset/prove", Map.of("ticket", t, "way", "email", "code", c)).ok().get("done").asBoolean());
            x.post("/auth/reset/finish", Map.of("ticket", t, "password", "dielli mbi mal")).fails(403);
            x.post("/auth/reset/email", Map.of("ticket", t)).ok();
            x.post("/auth/reset/prove", Map.of("ticket", t, "way", "email", "code", p.code(mail))).fails(400);
            assertTrue(x.post("/auth/reset/prove", Map.of("ticket", t, "way", "app", "code", code(phone.secret, 0))).ok().get("done").asBoolean());
            x.post("/auth/reset/finish", Map.of("ticket", t, "password", "12345678")).fails(400); // i dobët; kërkesa mbetet
            x.token = x.post("/auth/reset/finish", Map.of("ticket", t, "password", "dielli mbi mal")).ok().get("token").asString();
            assertTrue(x.get("/auth/me").ok().get("twoStep").asBoolean(), "rivendosja nuk e fik hapin e dytë");
            m.owner.get("/auth/me").fails(401); // pajisjet e tjera dolën
            new Client().post("/auth/login", Map.of("username", user, "password", "fjalekalim1-ri")).fails(401);
            new Client().post("/auth/reset/finish", Map.of("ticket", t, "password", "tjetër fjalë")).fails(400);
            assertTrue(p.letter(mail).contains("ndryshua"));
            assertTrue(x.get("/audit").ok().toString().contains("Rivendosi fjalëkalimin"));

            // Kod rezervë + aplikacion nuk varen nga email-i; i njëjti kod rezervë nuk vlen dy herë.
            Client y = new Client();
            t = y.post("/auth/reset/start", Map.of("username", user)).ok().get("ticket").asString();
            y.post("/auth/reset/prove", Map.of("ticket", t, "way", "spare", "code", phone.spare.get(0).toLowerCase())).ok();
            y.post("/auth/reset/prove", Map.of("ticket", t, "way", "spare", "code", phone.spare.get(1))).fails(400);
            y.post("/auth/reset/prove", Map.of("ticket", t, "way", "app", "code", code(phone.secret, 1))).ok();
            y.post("/auth/reset/finish", Map.of("ticket", t, "password", "hëna mbi det")).ok();
            t = y.post("/auth/reset/start", Map.of("username", user)).ok().get("ticket").asString();
            y.post("/auth/reset/prove", Map.of("ticket", t, "way", "spare", "code", phone.spare.get(0))).fails(400);

            // Pas gjashtë tentimeve bileta mbyllet, edhe për kodin e saktë.
            for (int i = 0; i < 5; i++) y.post("/auth/reset/prove", Map.of("ticket", t, "way", "spare", "code", "ABCDE-FGHJK")).fails(400);
            assertEquals("reset_over", y.post("/auth/reset/prove", Map.of("ticket", t, "way", "spare", "code", phone.spare.get(2))).fails(400).body().get("code").asString());
        }
    }

    @Test
    void resetSaysNothingAboutWhichAccountsExist() throws Exception {
        try (Post p = post()) {
            Market m = new Market();
            m.staff("arka", List.of("pos.sell"));
            for (String user : List.of("nuk-ekziston-" + m.tag, "arka" + m.tag, "own" + m.tag)) {
                Client x = new Client();
                var a = x.post("/auth/reset/start", Map.of("username", user)).ok();
                String t = a.get("ticket").asString();
                assertEquals(43, t.length());
                x.post("/auth/reset/email", Map.of("ticket", t)).ok();
                for (String way : List.of("email", "app", "spare")) assertEquals("bad_code", x.post("/auth/reset/prove", Map.of("ticket", t, "way", way, "code", "123456")).fails(400).body().get("code").asString());
                x.post("/auth/reset/finish", Map.of("ticket", t, "password", "dielli mbi mal")).fails(403);
            }
            assertNull(p.box.poll(1, java.util.concurrent.TimeUnit.SECONDS));
            // Një biletë tjetër nuk e përdor dot kodin e dikujt tjetër.
            Client x = new Client();
            for (int i = 0; i < 6; i++) x.post("/auth/reset/start", Map.of("username", "shume" + m.tag)).ok();
            x.post("/auth/reset/start", Map.of("username", "shume" + m.tag)).fails(429);
        }
    }

    @Test
    void theSecondStepTakesEmailSpareOrATrustedDevice() throws Exception {
        try (Post p = post()) {
            Market m = new Market();
            String user = "own" + m.tag, mail = m.tag + "@prova.test";
            Phone phone = secure(m, p, mail);
            var in = new HashMap<String, Object>(Map.of("username", user, "password", "fjalekalim1-ri"));
            Client x = new Client();
            x.post("/auth/login/email", Map.of("username", user, "password", "gabim-gabim")).fails(401);
            in.put("ticket", x.post("/auth/login/email", in).ok().get("ticket").asString());
            String c = p.code(mail);
            in.put("code", wrong(c));
            x.post("/auth/login", in).fails(401);
            in.put("code", c);
            in.put("trust", true);
            String device = x.post("/auth/login", in).ok().get("device").asString();
            x.post("/auth/login", in).fails(401); // kodi vlen një herë
            var known = new HashMap<String, Object>(Map.of("username", user, "password", "fjalekalim1-ri", "device", device));
            m.owner.token = x.post("/auth/login", known).ok().get("token").asString();
            Market other = new Market();
            Phone o2 = secure(other, p, other.tag + "@prova.test");
            x.post("/auth/login", Map.of("username", "own" + other.tag, "password", "fjalekalim1-ri", "device", device)).fails(401); // shenja është e një llogarie

            // Veprimet e ndjeshme duan edhe kod; telefoni i ri e zëvendëson të vjetrin dhe besimin.
            var pass = Map.of("password", "fjalekalim1-ri");
            assertEquals("code_required", m.owner.post("/auth/two-step/start", pass).fails(400).body().get("code").asString());
            m.owner.post("/auth/two-step/codes", pass).fails(400);
            m.owner.post("/auth/email", Map.of("password", "fjalekalim1-ri", "email", "tjeter@prova.test")).fails(400);
            var spare = m.owner.post("/auth/two-step/codes", Map.of("password", "fjalekalim1-ri", "code", phone.spare.get(0))).ok().get("codes");
            m.owner.post("/auth/two-step/codes", Map.of("password", "fjalekalim1-ri", "code", phone.spare.get(1))).fails(400);
            String t = m.owner.post("/auth/code", null).ok().get("ticket").asString();
            String fresh = m.owner.post("/auth/two-step/start", Map.of("password", "fjalekalim1-ri", "ticket", t, "code", p.code(mail))).ok().get("secret").asString();
            x.post("/auth/login", known).ok(); // i vjetri vlen derisa i riu konfirmohet
            m.owner.post("/auth/two-step/confirm", Map.of("code", code(fresh, 0))).ok();
            x.post("/auth/login", known).fails(401);
            known.put("code", spare.get(0).asString());
            x.post("/auth/login", known).fails(401);
        }
    }

    @Test
    void theAdminResetKeepsTheSecondStepUnlessAsked() throws Exception {
        try (Post p = post()) {
            Market m = new Market();
            String user = "own" + m.tag, mail = m.tag + "@prova.test";
            Phone phone = secure(m, p, mail);
            String url = "/admin/businesses/" + m.businessId + "/reset-owner";
            admin().post(url, Map.of("password", "perkohsisht-7")).ok();
            for (String l = p.letter(mail); !l.contains("Administratori rivendosi"); ) l = p.letter(mail);
            assertEquals("code_required", new Client().post("/auth/login", Map.of("username", user, "password", "perkohsisht-7")).fails(401).body().get("code").asString());
            admin().post(url, Map.of("password", "perkohsisht-8", "dropTwoStep", true)).ok();
            Client c = new Client().login(user, "perkohsisht-8");
            assertTrue(c.get("/auth/me").ok().get("mustChangePassword").asBoolean());
            c.get("/products").fails(403);
            // I përkohshmi skadon pas tri ditësh; i zgjedhuri nga pronari jo.
            db.exec("update users set temp_until = now() - interval '1 minute' where username = :u", "u", user);
            assertTrue(new Client().post("/auth/login", Map.of("username", user, "password", "perkohsisht-8")).fails(403).body().toString().contains("skaduar"));
            c.post("/auth/password", Map.of("current", "perkohsisht-8", "next", "dielli mbi mal")).ok();
            new Client().login(user, "dielli mbi mal").get("/products").ok();
            assertTrue(c.get("/audit").ok().toString().contains("Super Admin"));
        }
    }

    @Test
    void theOwnerCanRequireTheSecondStep() {
        Market m = new Market();
        Client man = m.staff("menaxher", List.of("products.manage"));
        var body = new HashMap<String, Object>(Map.of("fullName", "Menaxher", "username", "menaxher" + m.tag, "active", true, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", List.of("products.manage"), "denied", List.of(), "twoStepRequired", true));
        String id = m.staffId("menaxher");
        m.owner.put("/staff/" + id, body).ok();
        assertEquals("two_step_required", man.get("/products").fails(403).body().get("code").asString());
        assertTrue(man.get("/auth/me").ok().get("twoStepDue").asBoolean());
        String secret = man.post("/auth/two-step/start", Map.of("password", "fjalekalim1-ri")).ok().get("secret").asString();
        man.post("/auth/two-step/confirm", Map.of("code", code(secret, 0))).ok();
        man.get("/products").ok();
        man.post("/auth/two-step/off", Map.of("password", "fjalekalim1-ri", "code", code(secret, 1))).fails(403);
        body.remove("twoStepRequired"); // aplikacioni i vjetër nuk e dërgon: mbetet siç ishte
        m.owner.put("/staff/" + id, body).ok();
        man.post("/auth/two-step/off", Map.of("password", "fjalekalim1-ri", "code", code(secret, 1))).fails(403);
        body.put("twoStepRequired", false);
        m.owner.put("/staff/" + id, body).ok();
        man.post("/auth/two-step/off", Map.of("password", "fjalekalim1-ri", "code", code(secret, 1))).ok();
    }

    @Test
    void aFinishedServerCannotBeSetUpAgain() {
        assertFalse(new Client().get("/info").ok().get("setup").asBoolean());
        new Client().post("/auth/setup", Map.of("code", "aaaa-bbbb-cccc", "username", "tjeter", "password", "dielli mbi mal")).fails(409);
        admin().post("/auth/two-step/off", Map.of("password", "admin-test-1", "code", "123456")).fails(403);
    }

    @Test
    void totpMatchesTheStandard() { // RFC 6238, shtojca B
        String secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
        assertEquals("287082", com.marketetos.auth.Totp.code(secret, 59 / 30));
        assertEquals("081804", com.marketetos.auth.Totp.code(secret, 1111111109L / 30));
        assertEquals("353130", com.marketetos.auth.Totp.code(secret, 20000000000L / 30));
    }

    @Test
    void fiscalCouponsAreVerifiedKeptAndSent() throws Exception {
        var got = new java.util.concurrent.LinkedBlockingQueue<JsonNode>();
        var answer = new java.util.concurrent.atomic.AtomicReference<>(new String[]{"503", "jo tani"});
        var atk = com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 18099), 0);
        atk.createContext("/pos/coupon", x -> {
            got.add(json.readTree(x.getRequestBody().readAllBytes()));
            byte[] out = answer.get()[1].getBytes();
            x.sendResponseHeaders(Integer.parseInt(answer.get()[0]), out.length);
            x.getResponseBody().write(out);
            x.close();
        });
        atk.start();
        try {
            Market m = new Market();
            var gen = java.security.KeyPairGenerator.getInstance("EC");
            gen.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"));
            var key = gen.generateKeyPair();
            String pem = "-----BEGIN PUBLIC KEY-----\n" + Base64.getEncoder().encodeToString(key.getPublic().getEncoded()) + "\n-----END PUBLIC KEY-----";
            var settings = Map.of("mode", "test", "fiscalNo", "F-1", "appId", 1234, "stores", List.of(Map.of("id", m.store, "branch", 1, "city", "Prishtinë")));
            m.owner.put("/fiscal/settings", settings).fails(400); // pa NUI
            db.exec("update businesses set tax_number = '601234567' where id = :b", "b", UUID.fromString(m.businessId));
            m.owner.put("/fiscal/settings", settings).ok();
            m.owner.put("/fiscal/registers/" + m.register, Map.of("pos", 1, "serials", true, "mode", "test", "publicKey", "x")).fails(400);
            m.owner.put("/fiscal/registers/" + m.register, Map.of("pos", 1, "mode", "test", "publicKey", pem)).fails(409); // versioni para 1.7.0
            m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok(); // para fiskalizimit, nuk numërohet si mungesë
            m.owner.put("/fiscal/registers/" + m.register, Map.of("pos", 1, "serials", true, "mode", "test", "publicKey", pem)).ok();

            var sale = m.sale("1", "1.99", "cash", "1.99");
            sale.put("fiscal", coupon(m, key.getPrivate(), 1, "1.99"));
            m.owner.post("/sales", sale).ok();
            m.owner.post("/sales", sale).ok();
            var wrong = m.sale("1", "1.99", "cash", "1.99");
            var bad = coupon(m, key.getPrivate(), 2, "1.99");
            bad.put("details", "bmRyeXNodWFy");
            wrong.put("fiscal", bad);
            m.owner.post("/sales", wrong).ok(); // shitja mbetet, kuponi shënohet me gabim
            m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok(); // pa kupon

            String list = "/fiscal/coupons?from=" + today() + "&to=" + today();
            var sender = app.getBean(com.marketetos.fiscal.FiscalSender.class);
            sender.send();
            assertTrue(got.isEmpty()); // disa sekonda i lihen arkës që ta kërkojë vetë
            aged();
            sender.send();
            assertEquals(sale.get("fiscal") instanceof Map<?, ?> f ? f.get("details") : null, got.take().get("details").asString());
            var after = m.owner.get(list).ok();
            assertEquals(1, after.get("totals").get("pending").asInt());
            assertEquals(1, after.get("totals").get("failed").asInt());
            assertEquals(1, after.get("missing").asInt());
            sender.send(); // ende s'ka ardhur koha e provës së dytë
            assertTrue(got.isEmpty());
            sender.wake("test");
            answer.set(new String[]{"200", "{\"message\":\"ok\",\"transaction_id\":77}"});
            sender.send();
            assertEquals(1, m.owner.get(list).ok().get("totals").get("sent").asInt());
            assertEquals("77", m.owner.get("/sales/" + sale.get("id")).ok().get("coupons").get(0).get("transactionNo").asString());

            var back = new HashMap<String, Object>(coupon(m, key.getPrivate(), 1_000_000_007L, "1.99"));
            back.put("reference", 1);
            m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "x", "fiscal", back)).ok();
            answer.set(new String[]{"400", "{\"error\":\"invalid reference\"}"});
            aged();
            sender.send();
            assertTrue(m.owner.get(list + "&status=failed").ok().get("rows").toString().contains("invalid reference"));
            assertEquals(1, m.owner.get("/fiscal/registers").ok().get(0).get("fiscalSerial").asInt());

            // Regjistrimi te ATK-ja: konfirmimi i biznesit dhe certifikata.
            String register = "/fiscal/registers/" + m.register;
            m.owner.post(register + "/verify", Map.of("pos", 2)).fails(409); // ATK-ja nuk e njeh
            atk.createContext("/ca/verify/601234567", x -> reply(x, got, "{\"business_name\":\"Prova\",\"verification_code\":\"K1\"}"));
            atk.createContext("/ca/signcsr", x -> reply(x, got, "{\"signed_certificate\":\"CERT\"}"));
            got.clear();
            assertEquals("K1", m.owner.post(register + "/verify", Map.of("pos", 2)).ok().get("verificationCode").asString());
            assertEquals("F-1", got.take().get("fiscalization_no").asString());
            var device = Map.of("pos", 2, "serials", true, "mode", "test", "publicKey", pem, "csr", "CSR", "businessName", "Prova", "verificationCode", "K1");
            var done = m.owner.put(register, device).ok();
            assertEquals("CERT", done.get("certificate").asString());
            assertEquals(2, done.get("serial").asInt()); // regjistrim i ri, numra të rinj
            assertEquals(601234567, got.take().get("business_id").asInt());
            m.owner.put(register, Map.of("pos", 2, "serials", true, "mode", "live", "publicKey", pem)).fails(400); // e vërteta kërkon ATK-në
            assertEquals(0, new Market().owner.get(list).ok().get("rows").size());
        } finally {
            atk.stop(0);
        }
    }

    private void reply(com.sun.net.httpserver.HttpExchange x, java.util.Queue<JsonNode> got, String body) throws java.io.IOException {
        got.add(json.readTree(x.getRequestBody().readAllBytes()));
        x.sendResponseHeaders(200, body.getBytes().length);
        x.getResponseBody().write(body.getBytes());
        x.close();
    }

    private Map<String, Object> coupon(Market m, java.security.PrivateKey key, long no, String total) throws Exception {
        String details = Base64.getEncoder().encodeToString(("kuponi " + no + "#" + m.tag).getBytes());
        var s = java.security.Signature.getInstance("SHA256withECDSA");
        s.initSign(key);
        s.update(details.getBytes());
        String sig = Base64.getEncoder().encodeToString(s.sign());
        return new HashMap<>(Map.ofEntries(Map.entry("id", UUID.randomUUID().toString()), Map.entry("registerId", m.register), Map.entry("no", no), Map.entry("reference", 0), Map.entry("verificationNo", "V" + no), Map.entry("total", total),
                Map.entry("vat", "0.30"), Map.entry("mode", "test"), Map.entry("issuedAt", java.time.Instant.now().toString()), Map.entry("details", details), Map.entry("signature", sig), Map.entry("qr", details + "|" + sig)));
    }

    private void aged() { db.exec("update fiscal_coupons set created_at = created_at - interval '1 minute' where status = 'pending'"); }

    /** Market me arkë të regjistruar për kupon fiskal dhe një ATK të rreme. */
    class Fiscal implements AutoCloseable {
        final Market m = new Market();
        final java.security.PrivateKey key;
        final com.sun.net.httpserver.HttpServer atk;
        final List<String> got = Collections.synchronizedList(new ArrayList<>());
        volatile String answer = "{\"message\":\"ok\",\"transaction_id\":77}";
        volatile int status = 200, delay = 0, caStatus = 400;
        volatile String ca; // përgjigja e regjistrimit, kur nuk është e zakonshmja
        final com.marketetos.fiscal.FiscalSender sender = app.getBean(com.marketetos.fiscal.FiscalSender.class);
        long serial, seq = 0;
        final String pem;

        Fiscal(String mode) throws Exception {
            atk = com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", mode.equals("live") ? 18098 : 18099), 0);
            atk.setExecutor(Executors.newCachedThreadPool());
            atk.createContext("/pos/coupon", x -> {
                String d = new String(Base64.getDecoder().decode(json.readTree(x.getRequestBody().readAllBytes()).get("details").asString()));
                got.add(d.split(" ")[1].split("#")[0]);
                try { Thread.sleep(delay); } catch (InterruptedException e) { throw new RuntimeException(e); }
                byte[] out = answer.getBytes();
                x.sendResponseHeaders(status, out.length);
                x.getResponseBody().write(out);
                x.close();
            });
            atk.createContext("/ca/", x -> {
                x.getRequestBody().readAllBytes();
                byte[] out = (ca != null ? ca : x.getRequestURI().getPath().contains("verify") ? "{\"business_name\":\"Prova\",\"verification_code\":\"K1\"}" : "{\"signed_certificate\":\"CERT\"}").getBytes();
                x.sendResponseHeaders(ca == null ? 200 : caStatus, out.length);
                x.getResponseBody().write(out);
                x.close();
            });
            atk.start();
            sender.wake(mode);
            // Të refuzuarit e provave të tjera do të provoheshin vetë gjatë kësaj.
            db.exec("update fiscal_coupons set status = 'replaced' where status = 'failed'");
            var gen = java.security.KeyPairGenerator.getInstance("EC");
            gen.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"));
            var pair = gen.generateKeyPair();
            key = pair.getPrivate();
            pem = "-----BEGIN PUBLIC KEY-----\n" + Base64.getEncoder().encodeToString(pair.getPublic().getEncoded()) + "\n-----END PUBLIC KEY-----";
            db.exec("update businesses set tax_number = '601234567' where id = :b", "b", UUID.fromString(m.businessId));
            m.owner.put("/fiscal/settings", settings(mode, 5130484)).ok();
            register(mode);
        }
        Map<String, Object> settings(String mode, long branch) {
            return Map.of("mode", mode, "fiscalNo", "F-1", "appId", 1234, "legalName", "Prova SH.P.K.", "vatNumber", "330123456", "stores", List.of(Map.of("id", m.store, "branch", branch, "city", "Prishtinë")));
        }
        void register(String mode) {
            var d = new HashMap<String, Object>(Map.of("pos", 1, "serials", true, "mode", mode, "publicKey", pem));
            if (mode.equals("live")) d.putAll(Map.of("csr", "CSR", "businessName", "Prova", "verificationCode", "K1"));
            serial = m.owner.put("/fiscal/registers/" + m.register, d).ok().get("serial").asLong();
        }
        Map<String, Object> next(String total, String mode) throws Exception {
            var c = coupon(m, key, serial * 1_000_000_000L + ++seq, total);
            c.put("mode", mode);
            c.put("dayNo", seq);
            c.put("branch", 5130484);
            c.put("pos", 1);
            return c;
        }
        Map<String, Object> sale(String mode) throws Exception {
            var s = m.sale("1", "1.99", "cash", "1.99");
            s.put("fiscal", next("1.99", mode));
            return s;
        }
        JsonNode send(Map<String, Object> sale) { return m.owner.post("/fiscal/coupons/" + ((Map<?, ?>) sale.get("fiscal")).get("id") + "/send", Map.of()).ok(); }
        @Override public void close() { atk.stop(0); sender.wake("test"); sender.wake("live"); }
    }

    @Test
    void theTillAsksTheTaxOfficeBeforePrinting() throws Exception {
        try (var f = new Fiscal("test")) {
            var first = f.sale("test");
            f.m.owner.post("/sales", first).ok();
            var r = f.send(first);
            assertEquals("sent", r.get("status").asString());
            assertFalse(r.get("offline").asBoolean());
            assertEquals("sent", f.send(first).get("status").asString()); // e dyta nuk e dërgon përsëri
            assertEquals(1, f.got.size());

            // ATK-ja hesht: arka pret pak, pastaj «OFFLINE»; tjetra nuk pret fare.
            f.delay = 7000;
            var second = f.sale("test");
            f.m.owner.post("/sales", second).ok();
            long t = System.currentTimeMillis();
            r = f.send(second);
            assertTrue(System.currentTimeMillis() - t < 6500);
            assertEquals("pending", r.get("status").asString());
            assertTrue(r.get("offline").asBoolean() && r.get("down").asBoolean());
            f.delay = 0;
            var third = f.sale("test");
            f.m.owner.post("/sales", third).ok();
            t = System.currentTimeMillis();
            assertTrue(f.send(third).get("offline").asBoolean());
            assertTrue(System.currentTimeMillis() - t < 1000);

            // Lidhja kthehet: arka i dërgon së pari dy të prapambeturit, sipas numrave.
            f.sender.wake("test");
            f.got.clear();
            var fourth = f.sale("test");
            f.m.owner.post("/sales", fourth).ok();
            r = f.send(fourth);
            assertEquals("sent", r.get("status").asString());
            assertFalse(r.get("offline").asBoolean());
            assertEquals(List.of("1000000002", "1000000003", "1000000004"), f.got);

            // Pas një ndërprerjeje të gjatë arka nuk i dërgon vetë: i riu del «OFFLINE» dhe të gjithë shkojnë me radhë.
            f.got.clear();
            for (int i = 0; i < 9; i++) f.m.owner.post("/sales", f.sale("test")).ok();
            var tenth = f.sale("test");
            f.m.owner.post("/sales", tenth).ok();
            assertTrue(f.send(tenth).get("offline").asBoolean());
            assertTrue(f.got.isEmpty());
            aged();
            f.sender.send();
            assertEquals(java.util.stream.LongStream.rangeClosed(1_000_000_005L, 1_000_000_014L).mapToObj(String::valueOf).toList(), f.got);
            r = f.m.owner.get("/fiscal/waiting?storeId=" + f.m.store).ok();
            assertEquals(0, r.get("waiting").asInt());
            assertFalse(r.get("down").asBoolean());
            var c = f.m.owner.get("/sales/" + second.get("id")).ok().get("coupons").get(0);
            assertEquals("sent", c.get("status").asString());
            assertTrue(c.get("offline").asBoolean()); // kopja mbetet «OFFLINE», si origjinali
            assertEquals(5130484, c.get("branch").asInt());

            // I refuzuari: nuk printohet, dhe shitja merr një kupon tjetër.
            f.status = 400;
            f.answer = "{\"error\":\"invalid unit\"}";
            var bad = f.sale("test");
            f.m.owner.post("/sales", bad).ok();
            r = f.send(bad);
            assertEquals("failed", r.get("status").asString());
            assertEquals(1, r.get("refused").asInt());
            assertTrue(r.get("error").asString().contains("invalid unit"));
            assertFalse(f.m.owner.get("/sales/" + bad.get("id")).ok().get("coupons").get(0).get("printed").asBoolean());
            var item = f.m.owner.get("/sales/" + bad.get("id")).ok().get("items").get(0).get("id").asString();
            f.m.owner.post("/sales/" + bad.get("id") + "/return", Map.of("id", UUID.randomUUID().toString(), "registerId", f.m.register, "reason", "x", "method", "cash", "restock", true, "items", List.of(Map.of("saleItemId", item, "qty", 1)))).fails(409);
            f.status = 200;
            f.answer = "{\"transaction_id\":78}";
            var again = f.next("1.99", "test");
            f.m.owner.post("/fiscal/sales/" + bad.get("id") + "/coupon", again).ok();
            f.m.owner.post("/fiscal/sales/" + bad.get("id") + "/coupon", again).ok(); // i njëjti
            f.m.owner.post("/fiscal/sales/" + bad.get("id") + "/coupon", f.next("1.99", "test")).fails(409); // e ka tashmë
            assertEquals("sent", f.m.owner.post("/fiscal/coupons/" + again.get("id") + "/send", Map.of()).ok().get("status").asString());
            var list = f.m.owner.get("/sales/" + bad.get("id")).ok().get("coupons");
            assertEquals(1, list.size());
            assertEquals("sent", list.get(0).get("status").asString());

            // Një market tjetër nuk e prek kuponin; arkëtari pa këtë pikë as.
            new Market().owner.post("/fiscal/coupons/" + again.get("id") + "/send", Map.of()).fails(404);
        }
    }

    /** KT 26.5: edhe i refuzuari provohet vetë, por gjithnjë e më rrallë, dhe kurrë pasi zëvendësohet. */
    @Test
    void aRefusedCouponIsTriedAgainByItself() throws Exception {
        try (var f = new Fiscal("test")) {
            f.status = 400;
            f.answer = "{\"error\":\"unknown unit\"}";
            var sale = f.sale("test");
            var other = f.sale("test");
            f.m.owner.post("/sales", sale).ok();
            f.m.owner.post("/sales", other).ok();
            assertEquals("failed", f.send(sale).get("status").asString());
            assertEquals("failed", f.send(other).get("status").asString());
            String id = ((Map<?, ?>) sale.get("fiscal")).get("id").toString(), late = ((Map<?, ?>) other.get("fiscal")).get("id").toString();
            f.got.clear();
            f.sender.send();
            assertTrue(f.got.isEmpty()); // ende jo: së paku një minutë
            f.sender.wake("test");
            for (int i = 0; i < 30; i++) {
                db.exec("update fiscal_coupons set next_try = now() where id = :id and attempts < 24", "id", UUID.fromString(id));
                f.sender.send();
            }
            assertEquals(23, f.got.size()); // pastaj vetëm me dorë
            assertTrue(new HashSet<>(f.got).size() == 1);

            // I dyti: ndërkohë ATK-ja e njeh njësinë, dhe i njëjti kupon pranohet pa e prekur askush.
            f.status = 200;
            f.answer = "{\"transaction_id\":81}";
            f.got.clear();
            // Gjatë dërgimit nuk mund të lëshohet një tjetër për të njëjtën shitje.
            db.exec("update fiscal_coupons set claimed_at = now() where id = :id", "id", UUID.fromString(late));
            f.m.owner.post("/fiscal/sales/" + other.get("id") + "/coupon", f.next("1.99", "test")).fails(409);
            db.exec("update fiscal_coupons set claimed_at = null, next_try = now() where id = :id", "id", UUID.fromString(late));
            f.sender.send();
            assertEquals(1, f.got.size());
            var c = f.m.owner.get("/sales/" + other.get("id")).ok().get("coupons").get(0);
            assertEquals("sent", c.get("status").asString());
            assertFalse(c.get("printed").asBoolean()); // origjinali ende duhet printuar
            f.m.owner.post("/fiscal/coupons/" + late + "/retry", null).ok(); // e pranoi vetë: nuk dërgohet dy herë
            assertEquals("sent", f.send(other).get("status").asString());
            assertEquals(1, f.got.size());

            // I pari merr kupon të ri; i vjetri nuk dërgohet më kurrë.
            f.m.owner.post("/fiscal/sales/" + sale.get("id") + "/coupon", f.next("1.99", "test")).ok();
            db.exec("update fiscal_coupons set next_try = now(), attempts = 0 where id = :id", "id", UUID.fromString(id));
            f.got.clear();
            f.sender.send();
            assertTrue(f.got.isEmpty()); // i riu i lihet arkës disa sekonda
            f.m.owner.post("/fiscal/coupons/" + id + "/retry", null).fails(409);
        }
    }

    @Test
    void manyTillsSendAtTheSameTimeAndEachCouponGoesOnce() throws Exception {
        try (var f = new Fiscal("test")) {
            f.delay = 40;
            var sales = new ArrayList<Map<String, Object>>();
            for (int i = 0; i < 24; i++) {
                var s = f.sale("test");
                f.m.owner.post("/sales", s).ok();
                sales.add(s);
            }
            aged(); // edhe puna në prapavijë i sheh
            try (var pool = Executors.newFixedThreadPool(12)) {
                pool.submit(f.sender::send);
                for (var s : sales) for (int k = 0; k < 2; k++) pool.submit(() -> f.send(s));
            }
            f.sender.send();
            // Puna e orarit mund ta ketë ende një kupon në dorë: ATK-ja e ka marrë, përgjigjja po shkruhet.
            for (int i = 0; i < 50 && f.m.owner.get("/fiscal/waiting?storeId=" + f.m.store).ok().get("waiting").asInt() > 0; i++) Thread.sleep(100);
            assertEquals(0, f.m.owner.get("/fiscal/waiting?storeId=" + f.m.store).ok().get("waiting").asInt(), () -> "" + db.list("select coupon_no, status, attempts, error, claimed_at, now() as tani from fiscal_coupons where status = 'pending'"));
            assertEquals(24, f.got.size(), () -> "" + f.got);
            assertEquals(24, new HashSet<>(f.got).size());
        }
    }

    @Test
    void withTheLiveCouponNothingIsSoldWithoutIt() throws Exception {
        try (var f = new Fiscal("live")) {
            var none = f.m.sale("1", "1.99", "cash", "1.99");
            assertEquals("coupon_required", f.m.owner.post("/sales", none).fails(409).body().get("code").asString());
            none.put("offline", true); // ka ndodhur pa internet: nuk humbet, por shihet
            none.put("soldAt", java.time.Instant.now().toString());
            f.m.owner.post("/sales", none).ok();
            var early = f.m.sale("1", "1.99", "cash", "1.99"); // para regjistrimit të arkës: nuk është mungesë
            early.putAll(Map.of("offline", true, "soldAt", java.time.Instant.now().minusSeconds(3600).toString()));
            f.m.owner.post("/sales", early).ok();
            var free = f.m.sale("1", "1.99", "cash", "1.99");
            free.put("items", List.of(Map.of("productId", f.m.product, "qty", 1, "unitPrice", "1.99", "discount", "1.99")));
            free.put("payments", List.of());
            f.m.owner.post("/sales", free).ok(); // zero euro
            var sale = f.sale("live");
            f.m.owner.post("/sales", sale).ok();
            assertEquals("sent", f.send(sale).get("status").asString());
            String list = "/fiscal/coupons?from=" + today() + "&to=" + today();
            assertEquals(1, f.m.owner.get(list).ok().get("missing").asInt());

            assertTrue(f.m.owner.get("/sales/" + none.get("id")).ok().get("couponDue").asBoolean());
            assertFalse(f.m.owner.get("/sales/" + sale.get("id")).ok().get("couponDue").asBoolean());
            var due = f.m.owner.get("/sales?status=uncouponed&from=" + today() + "&to=" + today()).ok();
            assertEquals(none.get("id"), due.get("rows").get(0).get("id").asString());
            assertEquals(1, due.get("rows").size());

            // Anulimi pa kupon nuk pranohet kur ATK-ja e ka shitjen.
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "gabim")).fails(409);
            var back = f.next("1.99", "live");
            back.put("reference", ((Map<?, ?>) sale.get("fiscal")).get("no"));
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "gabim", "fiscal", back)).ok();
            assertEquals("sent", f.send(Map.of("fiscal", back)).get("status").asString());

            // Anulimi i një kuponi që ATK-ja ende nuk e ka: nuk niset para tij.
            var late = f.sale("live");
            f.m.owner.post("/sales", late).ok();
            var cancel = f.next("1.99", "live");
            cancel.put("reference", ((Map<?, ?>) late.get("fiscal")).get("no"));
            f.m.owner.post("/sales/" + late.get("id") + "/void", Map.of("reason", "gabim", "fiscal", cancel)).ok();
            db.exec("update fiscal_coupons set attempts = 1 where status = 'pending' and type = 1"); // sikur shitja të ishte e një arke tjetër
            assertEquals("pending", f.send(Map.of("fiscal", cancel)).get("status").asString());
            f.got.clear();
            aged();
            f.sender.send();
            assertEquals(List.of("" + ((Map<?, ?>) late.get("fiscal")).get("no")), f.got);
            f.sender.send();
            assertEquals(2, f.got.size());

            // Një shitje me kupon të refuzuar anulohet pa kupon: nuk ka çka t'i anulohet ATK-së.
            f.status = 400;
            f.answer = "{\"error\":\"x\"}";
            var bad = f.sale("live");
            f.m.owner.post("/sales", bad).ok();
            f.send(bad);
            f.m.owner.post("/sales/" + bad.get("id") + "/void", Map.of("reason", "gabim")).ok();
            assertEquals(0, f.m.owner.get("/fiscal/waiting?storeId=" + f.m.store).ok().get("refused").asInt());

            // Kuponi nga blloku i letrës: me datën e vet, vetëm një herë, vetëm nga kush ka të drejtë.
            var paper = f.sale("live");
            paper.put("offline", true);
            paper.put("paperNo", "000145");
            f.m.owner.post("/sales", paper).fails(400); // pa datë
            String when = java.time.Instant.now().minusSeconds(5400).truncatedTo(java.time.temporal.ChronoUnit.SECONDS).toString();
            paper.put("soldAt", when);
            var bare = new HashMap<>(paper);
            bare.remove("fiscal");
            f.m.owner.post("/sales", bare).fails(409);
            f.m.staff("ark", List.of("pos.sell")).post("/sales", paper).fails(403);
            f.m.owner.post("/sales", paper).ok();
            var twice = f.sale("live");
            twice.putAll(Map.of("offline", true, "paperNo", "000145", "soldAt", when));
            f.m.owner.post("/sales", twice).fails(409);
            var kept = f.m.owner.get("/sales/" + paper.get("id")).ok();
            assertEquals("000145", kept.get("paperNo").asString());
            assertEquals(1, f.m.owner.get(list).ok().get("missing").asInt()); // blloku ka orë më të hershme, por nuk e zhvendos fillimin
            assertEquals(when, kept.get("soldAt").asString());
            assertTrue(kept.get("coupons").get(0).get("offline").asBoolean());

            // Eksporti për ATK-në, dhe shënimi i tij.
            for (String part : List.of("coupons", "waiting", "log")) {
                var e = f.m.owner.post("/fiscal/export", Map.of("part", part, "from", today(), "to", today())).ok();
                assertEquals("Prova SH.P.K.", e.get("business").get("name").asString());
                assertTrue(e.get("rows").size() > 0, part);
            }
            String log = f.m.owner.post("/fiscal/export", Map.of("part", "log", "from", today(), "to", today())).ok().get("rows").toString();
            for (String x : List.of("Nxori të dhënat për ATK-në (kuponët)", "atk.refused", "atk.sent", "Hyri në program", "Shitja #")) assertTrue(log.contains(x), x);
            f.m.staff("fin", List.of("reports.view", "audit.view")).post("/fiscal/export", Map.of("part", "log", "from", today(), "to", today())).fails(403);

            // Numri i njësisë ndryshon: arka duhet regjistruar përsëri, me numra të rinj.
            long before = f.serial;
            f.m.owner.put("/fiscal/settings", f.settings("live", 5130484)).ok();
            assertFalse(f.m.owner.get("/fiscal/registers").ok().get(0).get("fiscalKey").isNull());
            f.m.owner.put("/fiscal/settings", f.settings("live", 5130485)).ok();
            assertTrue(f.m.owner.get("/fiscal/registers").ok().get(0).get("fiscalKey").isNull());
            f.register("live");
            assertTrue(f.serial > before);
        }
    }

    @Test
    void theHistoryIsEncryptedAndAnyChangeIsFound() {
        Market m = new Market();
        m.owner.post("/auth/entered", Map.of("where", "ARKA-1")).ok();
        var sealer = app.getBean(com.marketetos.core.AuditSealer.class);
        sealer.seal();
        UUID b = UUID.fromString(m.businessId);
        for (var r : db.list("select summary, seal_no from audit_log where business_id = :b", "b", b)) assertTrue(r.str("summary").startsWith("h1:") && r.get("sealNo") != null);
        String seen = m.owner.get("/audit?from=" + today() + "&to=" + today()).ok().toString();
        for (String x : List.of("Hyri në program", "Hyri me PIN te pajisja «ARKA-1»", "Hapi arkën")) assertTrue(seen.contains(x), x);
        var ok = m.owner.get("/audit/check").ok();
        assertTrue(ok.get("protected").asBoolean() && ok.get("checked").asInt() >= 3 && !ok.has("broken"));

        // Një tekst i ndryshuar, një rresht i kopjuar nga tjetri, një rresht i fshirë në mes, dhe i fundit i fshirë.
        var rows = db.list("select id, seal_no, summary, user_name, seal from audit_log where business_id = :b order by seal_no", "b", b);
        var x = rows.get(1);
        db.exec("update audit_log set summary = 'Asgjë' where id = :i", "i", x.get("id"));
        assertEquals(2, m.owner.get("/audit/check").ok().get("broken").get("no").asInt());
        db.exec("update audit_log set summary = :s where id = :i", "s", rows.get(0).str("summary"), "i", x.get("id"));
        assertEquals(2, m.owner.get("/audit/check").ok().get("broken").get("no").asInt());
        db.exec("update audit_log set summary = :s, user_name = 'Dikush' where id = :i", "s", x.str("summary"), "i", x.get("id"));
        assertEquals(2, m.owner.get("/audit/check").ok().get("broken").get("no").asInt());
        db.exec("update audit_log set user_name = :s where id = :i", "s", x.str("userName"), "i", x.get("id"));
        assertFalse(m.owner.get("/audit/check").ok().has("broken"));
        db.exec("delete from audit_log where id = :i", "i", rows.getLast().get("id"));
        assertEquals(rows.size(), m.owner.get("/audit/check").ok().get("broken").get("no").asInt());

        // Historia e një versioni të mëparshëm, me tekst të hapur, mbyllet në herën e parë.
        Market old = new Market();
        db.exec("update audit_log set summary = 'E vjetër', seal = null, seal_no = null where business_id = :b", "b", UUID.fromString(old.businessId));
        db.exec("delete from audit_heads where business_id = :b", "b", UUID.fromString(old.businessId));
        sealer.seal();
        assertFalse(old.owner.get("/audit/check").ok().has("broken"));
        assertTrue(old.owner.get("/audit?from=" + today() + "&to=" + today()).ok().toString().contains("E vjetër"));
        m.staff("dep", List.of("stock.view")).get("/audit/check").fails(403);
    }

    @Test
    void newVersionsAreWrittenInTheHistory() throws Exception {
        // Serveri dhe aplikacioni dalin gjithmonë bashkë, me të njëjtin numër.
        String v = app.getBean(com.marketetos.core.AppProps.class).version();
        assertTrue(java.nio.file.Files.readString(java.nio.file.Path.of("../app/pubspec.yaml")).contains("\nversion: " + v + "+"), v);

        Market m = new Market();
        var program = app.getBean(com.marketetos.core.ProgramLog.class);
        db.exec("delete from program_log");
        program.started("1.6.0", "aaaa");
        program.started("1.6.0", "aaaa"); // një rindezje e zakonshme nuk shënohet
        program.started("1.7.0", "bbbb");
        program.started("1.7.0", "cccc");
        String id = UUID.randomUUID().toString(), secret = "A".repeat(43) + "=";
        var device = new HashMap<String, Object>(Map.of("name", "ARKA-1", "secret", secret));
        m.owner.put("/devices/" + id, device).ok(); // versioni para 1.7.0 nuk e tregon numrin e vet
        for (String x : List.of("1.7.0 (windows)", "1.7.0 (windows)", "1.8.0 (windows)")) {
            device.put("version", x);
            m.owner.put("/devices/" + id, device).ok();
        }
        device.put("version", "<script>");
        m.owner.put("/devices/" + id, device).fails(400);
        var seen = new ArrayList<String>();
        for (JsonNode r : m.owner.get("/audit?type=system&from=" + today() + "&to=" + today()).ok()) seen.addFirst(r.get("summary").asString());
        assertEquals(List.of("Programi i serverit: versioni 1.6.0, shenja aaaa", "Programi i serverit: versioni 1.6.0 → 1.7.0, shenja bbbb", "Programi i serverit u ndryshua pa ndryshuar versionin (1.7.0): shenja bbbb → cccc",
                "Aplikacioni te pajisja «ARKA-1»: versioni 1.7.0 (windows)", "Aplikacioni te pajisja «ARKA-1»: versioni 1.7.0 (windows) → 1.8.0 (windows)"), seen);
        app.getBean(com.marketetos.core.AuditSealer.class).seal();
        assertFalse(m.owner.get("/audit/check").ok().has("broken"));
        assertEquals(secret, m.owner.post("/devices/keys", Map.of("password", "fjalekalim1-ri")).ok().get(0).get("secret").asString());
    }

    @Test
    void stockPolicyWarnsBlocksOrAllows() {
        Market m = new Market();
        var business = new HashMap<String, Object>(Map.of("name", "X", "vatRegistered", true, "defaultVat", 18, "receiptFooter", "", "expiryAlertDays", 7));
        assertEquals("warn", m.owner.get("/auth/me").ok().get("business").get("stockPolicy").asString());
        m.owner.post("/sales", m.sale("11", "1.99", "cash", "21.89")).ok(); // paralajmërimi është punë e arkës
        eq("-1", m.stock());
        business.put("stockPolicy", "block");
        m.owner.put("/settings/business", business).ok();
        var r = m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99"));
        assertEquals("no_stock", r.fails(409).body().get("code").asString());
        eq("-1", m.stock());
        var late = m.sale("1", "1.99", "cash", "1.99");
        late.put("offline", true);
        m.owner.post("/sales", late).ok(); // ka ndodhur tashmë
        eq("-2", m.stock());
        business.remove("stockPolicy");
        m.owner.put("/settings/business", business).ok(); // aplikacioni i vjetër nuk e ndryshon
        assertEquals("block", m.owner.get("/auth/me").ok().get("business").get("stockPolicy").asString());
        business.put("stockPolicy", "tjetër");
        m.owner.put("/settings/business", business).fails(400);
    }

    @Test
    void twoPeopleAtOnce() {
        Market m = new Market();
        Client worker = m.staff("dep", List.of("products.manage", "products.price"));
        String seen = worker.get("/products").ok().get(0).get("updatedAt").asString();
        m.owner.put("/products/" + m.product + "/price", Map.of("salePrice", 2.5)).ok();
        var edit = new HashMap<String, Object>(Map.of("name", "Qumësht i ri", "unit", "copë", "salePrice", 1.99, "vatRate", 18, "updatedAt", seen));
        assertEquals("changed", worker.put("/products/" + m.product, edit).fails(409).body().get("code").asString());
        eq("2.5", m.owner.get("/products").ok().get(0).get("salePrice").decimalValue());
        edit.put("updatedAt", worker.get("/products").ok().get(0).get("updatedAt").asString());
        worker.put("/products/" + m.product, edit).ok();
        // E drejta e hequr vlen menjëherë, edhe për atë që është i kyçur.
        m.owner.put("/staff/" + m.staffId("dep"), Map.of("fullName", "dep", "username", "dep" + m.tag, "active", true, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", List.of("products.manage"), "denied", List.of())).ok();
        worker.put("/products/" + m.product + "/price", Map.of("salePrice", 1)).fails(403);
        m.owner.put("/staff/" + m.staffId("dep"), Map.of("fullName", "dep", "username", "dep" + m.tag, "active", false, "allStores", true, "storeIds", List.of(), "roleIds", List.of(), "granted", List.of(), "denied", List.of())).ok();
        worker.get("/products").fails(401);
    }

    @Test
    void theSameInvoiceIsNotReceivedTwiceByMistake() {
        Market m = new Market();
        String supplier = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString();
        var buy = new HashMap<String, Object>(Map.of("id", UUID.randomUUID(), "storeId", m.store, "supplierId", supplier, "invoiceNumber", "F-77", "items", List.of(Map.of("productId", m.product, "qty", 5, "unitCost", 1))));
        m.owner.post("/supply/purchases", buy).ok();
        m.owner.post("/supply/purchases", buy).ok(); // ridërgim i të njëjtit pranim
        buy.put("id", UUID.randomUUID());
        buy.put("invoiceNumber", " f-77 ");
        assertEquals("duplicate_invoice", m.owner.post("/supply/purchases", buy).fails(409).body().get("code").asString());
        eq("15", m.stock());
        buy.put("confirmed", true);
        m.owner.post("/supply/purchases", buy).ok();
        eq("20", m.stock());
    }

    @Test
    void deviceKeysAreKeptForTheOwnerOnly() {
        Market m = new Market(), other = new Market();
        String id = UUID.randomUUID().toString(), secret = Base64.getEncoder().encodeToString(new byte[32]), fake = Base64.getEncoder().encodeToString("x".repeat(32).getBytes());
        Client cashier = m.staff("ark", List.of("pos.sell")), manager = m.staff("men", List.of("settings.manage"));
        cashier.put("/devices/" + id, Map.of("name", "Arka 1", "secret", secret)).ok();
        cashier.put("/devices/" + id, Map.of("name", "Arka 1", "secret", fake)).ok(); // nuk e ndryshon çelësin
        cashier.post("/devices/keys", Map.of("password", "fjalekalim1-ri")).fails(403);
        manager.post("/devices/keys", Map.of("password", "fjalekalim1-ri")).fails(403);
        assertFalse(manager.get("/devices").ok().toString().contains(secret));
        m.owner.post("/devices/keys", Map.of("password", "gabim")).fails(400);
        assertEquals(secret, m.owner.post("/devices/keys", Map.of("password", "fjalekalim1-ri")).ok().get(0).get("secret").asString());
        assertEquals(0, other.owner.post("/devices/keys", Map.of("password", "fjalekalim1-ri")).ok().size());
        m.owner.post("/devices/" + id + "/encryption", Map.of("password", "fjalekalim1-ri", "on", false)).ok();
        assertTrue(m.owner.get("/audit").ok().toString().contains("Fiku enkriptimin"));
        other.owner.post("/devices/" + id + "/encryption", Map.of("password", "fjalekalim1-ri", "on", false)).fails(404);
    }

    @Test
    void marketCopyRestoresEverythingButPasswords() throws Exception {
        Market m = new Market(), other = new Market();
        String customer = m.owner.post("/customers", Map.of("name", "K", "openingDebt", 7)).ok().get("id").asString(), supplier = m.owner.post("/supply/suppliers", Map.of("name", "D")).ok().get("id").asString();
        var sale = m.sale("2", "1.99", "credit", "3.98");
        sale.put("customerId", customer);
        m.owner.post("/sales", sale).ok();
        var cash = m.sale("1", "1.99", "cash", "1.99");
        m.owner.post("/sales", cash).ok();
        String line = m.owner.get("/sales/" + cash.get("id")).ok().get("items").get(0).get("id").asString();
        m.owner.post("/sales/" + cash.get("id") + "/return", Map.of("id", UUID.randomUUID(), "registerId", m.register, "reason", "x", "method", "cash", "restock", true, "items", List.of(Map.of("saleItemId", line, "qty", 1)))).ok();
        m.owner.post("/supply/purchases", Map.of("id", UUID.randomUUID(), "storeId", m.store, "supplierId", supplier, "items", List.of(Map.of("productId", m.product, "qty", 5, "unitCost", 1.1)))).ok();
        m.owner.post("/expenses", Map.of("id", UUID.randomUUID(), "storeId", m.store, "category", "Rryma", "amount", 3, "method", "till", "registerId", m.register)).ok();
        // Pjesët e 1.8.0: shpenzimi që përsëritet i paguar dhe i kapërcyer, kthimi te distributori, orët, rroga dhe paradhënia.
        String month = LocalDate.now(ZONE).withDayOfMonth(1).toString(), rule = id();
        m.owner.post("/expenses/recurring", Map.of("id", rule, "storeId", m.store, "category", "Qiraja", "amount", 300, "day", 1, "every", 1, "startsOn", LocalDate.now(ZONE).minusMonths(3).toString())).ok();
        m.owner.post("/expenses/recurring/" + rule + "/skip", Map.of("month", LocalDate.parse(month).minusMonths(1).toString())).ok();
        m.owner.post("/expenses", Map.of("id", id(), "storeId", m.store, "category", "Qiraja", "amount", 300, "method", "bank", "recurringId", rule, "forMonth", month)).ok();
        m.owner.post("/supply/returns", Map.of("id", id(), "storeId", m.store, "supplierId", supplier, "items", List.of(Map.of("productId", m.product, "qty", 1, "unitCost", 1.1, "expiryDate", month)), "fromDebt", 1.1)).ok();
        Client worker = m.staff("pun", List.of("pos.sell"));
        String who = m.staffId("pun");
        worker.post("/staff/clock", Map.of("id", id(), "in", true, "storeId", m.store)).ok();
        m.owner.put("/staff/" + who + "/pay", Map.of("kind", "hour", "amount", 3)).ok();
        m.owner.post("/expenses", Map.of("id", id(), "storeId", m.store, "category", "Pagat", "amount", 20, "method", "bank", "staffId", who, "staffKind", "advance", "forMonth", month)).ok();
        m.owner.get("/stock/today?storeId=" + m.store).ok();
        Client manager = m.staff("men", List.of("settings.manage"));
        manager.get("/settings/copy").fails(403);

        byte[] copy = raw("GET", "/settings/copy", m.owner, null).body();
        String text = new String(new java.util.zip.GZIPInputStream(new java.io.ByteArrayInputStream(copy)).readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
        assertFalse(text.contains("$2a$") || text.contains("password_hash"));
        assertFalse(text.contains(other.product));

        // Çdo tabelë e marketit është ose në kopje, ose e lënë jashtë me qëllim.
        var all = new TreeSet<String>();
        db.list("select table_name from information_schema.columns where column_name = 'business_id' and table_schema = 'public'").forEach(t -> all.add(t.str("tableName")));
        var known = new TreeSet<>(com.marketetos.copy.CopyTables.all());
        assertEquals(all, known);

        assertEquals(409, raw("POST", "/admin/restore", admin(), copy).statusCode()); // ekziston
        UUID b = UUID.fromString(m.businessId);
        String before = print(b), history = history(b);
        for (String t : com.marketetos.copy.CopyTables.reversed()) db.exec("delete from " + t + " where business_id = :b", "b", b);
        db.exec("delete from businesses where id = :b", "b", b);
        assertEquals(400, raw("POST", "/admin/restore", admin(), Arrays.copyOf(copy, copy.length / 2)).statusCode()); // e prerë
        assertEquals(400, raw("POST", "/admin/restore", admin(), "jo kopje".getBytes()).statusCode());
        assertTrue(db.find("select id from businesses where id = :b", "b", b).isEmpty());
        assertEquals(403, raw("POST", "/admin/restore", other.owner, copy).statusCode());
        var back = raw("POST", "/admin/restore", admin(), copy);
        assertEquals(200, back.statusCode(), new String(back.body()));
        assertEquals(before, print(b));
        assertEquals(history, history(b));
        assertTrue(text.contains("Hyri në program")); // kopja hapet edhe në një server me çelës tjetër

        assertEquals(401, new Client().post("/auth/login", Map.of("username", "own" + m.tag, "password", "fjalekalim1-ri")).status());
        admin().post("/admin/businesses/" + b + "/reset-owner", Map.of("password", "fjalekalim1")).ok();
        Client again = new Client().loginAndChange("own" + m.tag, "fjalekalim1");
        eq("12", again.get("/products").ok().get(0).get("qty").decimalValue()); // 10 - 2 - 1 + 1 + 5 - 1
        eq("20", one(again.get("/staff/pay?month=" + month).ok(), who).get("advance").decimalValue());
    }

    private String history(UUID business) {
        var key = app.getBean(com.marketetos.core.LogKey.class);
        return db.list("select summary from audit_log where business_id = :b order by id", "b", business).stream().map(x -> key.open(x.str("summary"))).collect(java.util.stream.Collectors.joining("|"));
    }

    private String print(UUID business) {
        var out = new StringBuilder();
        for (String t : com.marketetos.copy.CopyTables.kept()) {
            String row = t.equals("users") ? "to_jsonb(x) - array['password_hash','must_change_password','last_login_at']" : t.equals("audit_log") ? "to_jsonb(x) - array['id','summary','seal','seal_no']" : Set.of("fiscal_log", "stock_movements", "customer_ledger").contains(t) ? "to_jsonb(x) - 'id'" : "to_jsonb(x)";
            var r = db.one("select count(*) as n, md5(coalesce(string_agg((" + row + ")::text, '' order by (" + row + ")::text), '')) as h from " + t + " x where business_id = :b", "b", business);
            out.append(t).append(' ').append(r.get("n")).append(' ').append(r.get("h")).append('\n');
        }
        return out.toString();
    }

    private HttpResponse<byte[]> raw(String method, String path, Client c, byte[] body) throws Exception {
        return http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Authorization", "Bearer " + c.token).header("Content-Type", "application/octet-stream")
                .method(method, body == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofByteArray());
    }

    @Test
    void recentSalesComeWithTheirLines() {
        Market m = new Market();
        m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok();
        var r = m.owner.get("/sales/recent?storeId=" + m.store).ok();
        assertEquals(1, r.size());
        assertEquals(m.product, r.get(0).get("items").get(0).get("productId").asString());
        m.staff("ark", List.of("pos.sell")).get("/sales/recent").fails(403);
    }

    // ───────────── Paraja, humbjet, lehtësimet, punëtorët ─────────────
    private static String id() { return UUID.randomUUID().toString(); }
    private static final java.time.ZoneId ZONE = java.time.ZoneId.of("Europe/Belgrade");
    private String supplier(Market m, String name, Object... more) {
        var b = new HashMap<String, Object>(Map.of("name", name));
        for (int i = 0; i < more.length; i += 2) b.put((String) more[i], more[i + 1]);
        return m.owner.post("/supply/suppliers", b).ok().get("id").asString();
    }
    private Map<String, Object> bill(Market m, String supplier, String product, Object qty, Object cost, Object... more) {
        var b = new HashMap<String, Object>(Map.of("id", id(), "storeId", m.store, "supplierId", supplier, "items", List.of(Map.of("productId", product, "qty", qty, "unitCost", cost))));
        for (int i = 0; i < more.length; i += 2) b.put((String) more[i], more[i + 1]);
        return b;
    }
    private BigDecimal debt(Market m, String supplier) {
        for (JsonNode s : m.owner.get("/supply/suppliers").ok()) if (s.get("id").asString().equals(supplier)) return s.get("debt").decimalValue();
        throw new AssertionError();
    }

    @Test
    void repeatingBillsAskEachMonthOnceAndCountInTheWeek() {
        Market m = new Market();
        LocalDate now = LocalDate.now(ZONE);
        String rent = id();
        var rule = new HashMap<String, Object>(Map.of("id", rent, "storeId", m.store, "category", "Qiraja", "amount", 300, "day", 31, "every", 1, "startsOn", now.withDayOfMonth(1).minusMonths(2).toString()));
        m.owner.post("/expenses/recurring", rule).ok();
        m.owner.post("/expenses/recurring", rule).ok(); // ridërgim
        var list = m.owner.get("/expenses/recurring").ok();
        assertEquals(1, list.size());
        // Data 31 te muaji i shkurtër është dita e fundit e tij.
        LocalDate first = now.withDayOfMonth(1).minusMonths(2), due = first.plusMonths(1).minusDays(1);
        assertEquals(due.toString(), list.get(0).get("due").asString());
        int late = list.get(0).get("late").asInt();
        assertEquals(2, late);

        var pay = new HashMap<String, Object>(Map.of("id", id(), "storeId", m.store, "category", "Qiraja", "amount", 310.5, "method", "till", "registerId", m.register, "recurringId", rent, "forMonth", first.toString()));
        m.owner.post("/expenses", pay).ok();
        m.owner.post("/expenses", pay).ok();
        eq("-260.5", m.expected());
        pay.put("id", id());
        assertTrue(m.owner.post("/expenses", pay).fails(409).body().get("message").asString().contains("paguar tashmë"));
        assertEquals(first.plusMonths(1).toString(), m.owner.get("/expenses/recurring").ok().get(0).get("month").asString());
        // Fshirja e pagesës e hap përsëri muajin.
        String paid = m.owner.get("/expenses?from=" + now.minusDays(1) + "&to=" + now).ok().get(0).get("id").asString();
        m.owner.call("DELETE", "/expenses/" + paid, null).ok();
        assertEquals(first.toString(), m.owner.get("/expenses/recurring").ok().get(0).get("month").asString());
        eq("50", m.expected());
        m.owner.post("/expenses/recurring/" + rent + "/skip", Map.of("month", first.toString())).ok();
        m.owner.post("/expenses/recurring/" + rent + "/skip", Map.of("month", first.toString())).ok();
        assertEquals(first.plusMonths(1).toString(), m.owner.get("/expenses/recurring").ok().get(0).get("month").asString());

        String s = supplier(m, "Distributori A");
        m.owner.post("/supply/purchases", bill(m, s, m.product, 10, 6, "dueDate", now.plusDays(7).toString())).ok();
        m.owner.post("/supply/purchases", bill(m, s, m.product, 10, 7, "dueDate", now.plusDays(8).toString())).ok();
        m.owner.post("/supply/purchases", bill(m, s, m.product, 1, 9)).ok();
        var w = m.owner.get("/reports/week").ok();
        BigDecimal bills = BigDecimal.ZERO;
        int seen = 0;
        for (JsonNode r : w.get("rows")) if (r.get("kind").asString().equals("supplier")) { eq("60", r.get("amount").decimalValue()); seen++; } else bills = bills.add(r.get("amount").decimalValue());
        assertEquals(1, seen);
        eq(bills.add(new BigDecimal(60)).toPlainString(), w.get("total").decimalValue());
        assertTrue(bills.compareTo(new BigDecimal(300)) >= 0);
        eq("9", w.get("undated").decimalValue());
        eq("50", w.get("cash").decimalValue());
        assertEquals(w.get("total").decimalValue(), m.owner.get("/dashboard").ok().get("week").get("total").decimalValue());
        // Secili sheh vetëm pjesën e vet.
        var spender = m.staff("shp", List.of("expenses.manage")).get("/reports/week").ok();
        assertTrue(spender.get("undated") == null && spender.get("cash") == null);
        for (JsonNode r : spender.get("rows")) assertEquals("expense", r.get("kind").asString());
        for (JsonNode r : m.staff("pag", List.of("supply.pay")).get("/reports/week").ok().get("rows")) assertEquals("supplier", r.get("kind").asString());

        rule.putAll(Map.of("amount", 350, "day", 5, "every", 12));
        m.owner.put("/expenses/recurring/" + rent, rule).ok();
        eq("350", m.owner.get("/expenses/recurring").ok().get(0).get("amount").decimalValue());
        rule.put("every", 5);
        m.owner.put("/expenses/recurring/" + rent, rule).fails(400);
        rule.putAll(Map.of("every", 1, "day", 32));
        m.owner.put("/expenses/recurring/" + rent, rule).fails(400);
        m.owner.call("DELETE", "/expenses/recurring/" + rent, null).ok();
        assertEquals(0, m.owner.get("/expenses/recurring").ok().size());
        // Marketi tjetër as nuk e sheh, as nuk e paguan.
        Market other = new Market();
        other.owner.put("/expenses/recurring/" + rent, rule).fails(400);
        rule.putAll(Map.of("day", 3));
        other.owner.put("/expenses/recurring/" + rent, rule).fails(404);
        var foreign = new HashMap<>(pay);
        foreign.putAll(Map.of("id", id(), "storeId", other.store, "method", "bank", "forMonth", now.withDayOfMonth(1).toString()));
        other.owner.post("/expenses", foreign).fails(404);
    }

    @Test
    void goodsGoBackToTheSupplierAndTheDebtFalls() {
        Market m = new Market();
        LocalDate now = LocalDate.now(ZONE);
        String s = supplier(m, "Kthimi"), other = supplier(m, "Tjetri");
        m.owner.post("/supply/purchases", bill(m, s, m.product, 10, 2, "invoiceNumber", "A1", "dueDate", now.minusDays(1).toString())).ok();
        eq("20", m.stock());
        eq("20", debt(m, s));
        var back = new HashMap<String, Object>(Map.of("id", id(), "storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 3, "unitCost", 2)), "reason", "Skadon", "fromDebt", 6));
        m.owner.post("/supply/returns", back).ok();
        m.owner.post("/supply/returns", back).ok(); // ridërgim
        eq("17", m.stock());
        eq("14", debt(m, s));
        var detail = m.owner.get("/supply/suppliers/" + s).ok();
        assertEquals("return", detail.get("payments").get(0).get("method").asString());
        eq("6", detail.get("purchases").get(0).get("paid").decimalValue());
        // Kthimi nuk është humbje malli dhe nuk e ndryshon fitimin.
        String range = "?from=" + now + "&to=" + now;
        eq("0", m.owner.get("/reports/finance" + range).ok().get("losses").decimalValue());
        // Më shumë se borxhi: pjesa tjetër me para, në arkë.
        back.putAll(Map.of("id", id(), "items", List.of(Map.of("productId", m.product, "qty", 8, "unitCost", 2)), "fromDebt", 16));
        m.owner.post("/supply/returns", back).fails(409);
        eq("17", m.stock());
        eq("14", debt(m, s));
        back.put("fromDebt", 14);
        m.owner.post("/supply/returns", back).fails(400);
        back.putAll(Map.of("method", "till", "registerId", m.register));
        m.owner.post("/supply/returns", back).ok();
        eq("9", m.stock());
        eq("0", debt(m, s));
        eq("52", m.expected());
        back.putAll(Map.of("id", id(), "fromDebt", 17));
        m.owner.post("/supply/returns", back).fails(400);
        back.putAll(Map.of("id", id(), "fromDebt", 0, "items", List.of(Map.of("productId", m.product, "qty", 0, "unitCost", 2))));
        m.owner.post("/supply/returns", back).fails(400);
        var list = m.owner.get("/supply/returns" + range).ok();
        assertEquals(2, list.size());
        eq("16", list.get(0).get("total").decimalValue());
        assertEquals(1, m.owner.get("/supply/returns/" + list.get(0).get("id").asString()).ok().get("items").size());
        eq("22", m.owner.get("/reports/saved" + range).ok().get("returned").get("total").decimalValue());
        // Pa internet: stoku dhe koha e vërtetë.
        String at = java.time.Instant.now().minusSeconds(7200).toString();
        back.putAll(Map.of("id", id(), "supplierId", other, "method", "bank", "items", List.of(Map.of("productId", m.product, "qty", "0.5", "unitCost", "1.3333"))));
        back.remove("registerId");
        m.owner.queued(id(), at, "/supply/returns", back).ok();
        eq("8.5", m.stock());
        eq("0.67", m.owner.get("/supply/returns?from=" + now.minusDays(1) + "&to=" + now).ok().valueStream().map(x -> x.get("total").decimalValue()).min(Comparator.naturalOrder()).orElseThrow());
        m.staff("ark", List.of("pos.sell")).post("/supply/returns", back).fails(403);
        new Market().owner.get("/supply/returns/" + list.get(0).get("id").asString()).fails(404);
    }

    @Test
    void expiringGoodsNameTheirSupplier() {
        Market m = new Market();
        String s = supplier(m, "Kosi", "phone", "044 111 222");
        m.owner.post("/supply/purchases", bill(m, s, m.product, 1, 1)).ok();
        var in = bill(m, s, m.product, 5, 1);
        in.put("items", List.of(Map.of("productId", m.product, "qty", 5, "unitCost", 1, "expiryDate", LocalDate.now(ZONE).plusDays(4).toString())));
        m.owner.post("/supply/purchases", in).ok();
        var x = m.owner.get("/stock/expiring?days=7").ok().get(0);
        assertEquals("Kosi", x.get("supplier").asString());
        assertEquals("044 111 222", x.get("supplierPhone").asString());
        eq("1", x.get("unitCost").decimalValue());
        assertNull(m.staff("stk", List.of("stock.view")).get("/stock/expiring?days=7").ok().get(0).get("unitCost"));
        // Çka u kthye ose u hoq me atë skadencë nuk pritet më të skadojë, edhe kur stoku tjetër mbetet.
        String day = LocalDate.now(ZONE).plusDays(4).toString();
        m.owner.post("/supply/returns", Map.of("id", id(), "storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 2, "unitCost", 1, "expiryDate", day)), "fromDebt", 2)).ok();
        eq("3", m.owner.get("/stock/expiring?days=7").ok().get(0).get("qty").decimalValue());
        m.owner.post("/stock/adjust", Map.of("storeId", m.store, "productId", m.product, "type", "waste", "qty", 3, "expiryDate", day)).ok();
        assertEquals(0, m.owner.get("/stock/expiring?days=7").ok().size());
        in.put("id", id());
        m.owner.post("/supply/purchases", in).ok(); // malli i ri me të njëjtën datë shihet përsëri
        eq("5", m.owner.get("/stock/expiring?days=7").ok().get(0).get("qty").decimalValue());
    }

    @Test
    void fiveProductsADayStayTheSameAndShowWhatIsMissing() {
        Market m = new Market();
        var ids = new ArrayList<String>();
        for (int i = 1; i <= 7; i++) ids.add(m.product("P" + i, "10", String.valueOf(i), "10"));
        m.product("Pa stok", "99", "90", "0");
        String url = "/stock/today?storeId=" + m.store;
        var first = m.owner.get(url).ok();
        assertEquals(List.of("P7", "P6", "P5", "P4", "P3"), first.valueStream().map(x -> x.get("name").asString()).toList());
        // Shitjet e ditës nuk e ndryshojnë listën.
        var sale = m.sale("1", "10", "cash", "10");
        sale.put("items", List.of(Map.of("productId", ids.get(0), "qty", 9, "unitPrice", 10)));
        sale.put("payments", List.of(Map.of("method", "cash", "amount", 90)));
        m.owner.post("/sales", sale).ok();
        assertEquals(first.toString(), m.owner.get(url).ok().toString());
        m.owner.post("/stock/inventory", Map.of("storeId", m.store, "items", List.of(Map.of("productId", ids.get(6), "counted", 7), Map.of("productId", ids.get(5), "counted", 10)))).ok();
        var after = m.owner.get(url).ok();
        assertTrue(after.get(0).get("counted").asBoolean() && after.get(1).get("counted").asBoolean() && !after.get(2).get("counted").asBoolean());
        eq("-3", after.get(0).get("diff").decimalValue());
        eq("0", after.get(1).get("diff").decimalValue());
        String day = LocalDate.now(ZONE).toString();
        var saved = m.owner.get("/reports/saved?from=" + day + "&to=" + day).ok().get("missing");
        eq("21", saved.get("total").decimalValue());
        assertEquals(1, saved.get("count").asInt());
        assertEquals(2, saved.get("counted").asInt());
        // Nesër: të numëruarat e sotme vijnë të fundit.
        db.exec("update count_lists set day = day - 1 where store_id = :s", "s", UUID.fromString(m.store));
        assertEquals(List.of("P5", "P4", "P1", "P3", "P2"), m.owner.get(url).ok().valueStream().map(x -> x.get("name").asString()).sorted(Comparator.comparing((String n) -> List.of("P5", "P4", "P1", "P3", "P2").indexOf(n))).toList());
        assertEquals(5, m.owner.get("/dashboard").ok().get("count").size());
        m.staff("ark", List.of("stock.view")).get(url).fails(403);
    }

    @Test
    void theCareReportShowsEachWorker() {
        Market m = new Market();
        Client a = m.staff("arta", List.of("pos.sell", "pos.discount", "sales.void", "sales.refund", "stock.adjust"));
        String who = m.staffId("arta"), day = LocalDate.now(ZONE).toString(), range = "from=" + day + "&to=" + day;
        var one = m.sale("2", "1.99", "cash", "3.98");
        a.post("/sales", one).ok();
        var less = m.sale("1", "1.99", "cash", "1.50");
        less.put("items", List.of(Map.of("productId", m.product, "qty", 1, "unitPrice", "1.99", "discount", "0.49")));
        a.post("/sales", less).ok();
        a.post("/sales/" + one.get("id") + "/void", Map.of("reason", "Gabim")).ok();
        var item = m.owner.get("/sales/" + less.get("id")).ok().get("items").get(0).get("id").asString();
        a.post("/sales/" + less.get("id") + "/return", Map.of("id", id(), "method", "cash", "registerId", m.register, "restock", true, "reason", "I prishur", "items", List.of(Map.of("saleItemId", item, "qty", 1)))).ok();
        a.post("/stock/adjust", Map.of("storeId", m.store, "productId", m.product, "type", "waste", "qty", 2, "note", "Thyer")).ok();
        a.post("/shifts/" + m.shift + "/close", Map.of("countedCash", 40)).ok();
        var rows = m.owner.get("/reports/staff?" + range).ok();
        JsonNode r = rows.valueStream().filter(x -> x.get("id").asString().equals(who)).findFirst().orElseThrow();
        for (var e : Map.of("sales", "1", "revenue", "1.50", "discounts", "1", "discounted", "0.49", "voids", "1", "voided", "3.98", "returns", "1", "returned", "1.50", "wrong", "1", "short", "-10").entrySet()) eq(e.getValue(), r.get(e.getKey()).decimalValue());
        eq("2", r.get("wasted").decimalValue());
        var events = m.owner.get("/reports/staff/" + who + "?" + range).ok();
        assertEquals(Set.of("void", "return", "discount", "till", "waste"), new HashSet<>(events.valueStream().map(x -> x.get("kind").asString()).toList()));
        a.get("/reports/staff?" + range).fails(403);
        assertEquals(0, new Market().owner.get("/reports/staff/" + who + "?" + range).ok().size());
    }

    @Test
    void hoursAndWagesAddUp() {
        Market m = new Market();
        Client a = m.staff("arta", List.of("pos.sell"));
        String who = m.staffId("arta"), month = LocalDate.now(ZONE).withDayOfMonth(1).toString();
        assertTrue(a.get("/staff/clock").ok().get("since").isNull());
        a.post("/staff/clock", Map.of("id", id(), "in", false, "storeId", m.store)).fails(409);
        var in = Map.of("id", id(), "in", true, "storeId", m.store);
        a.post("/staff/clock", in).ok();
        a.post("/staff/clock", Map.of("id", id(), "in", true, "storeId", m.store)).ok(); // pajisja e dytë: e njëjta hyrje
        assertFalse(a.get("/staff/clock").ok().get("since").isNull());
        db.exec("update work_hours set started_at = now() - interval '90 minutes' where user_id = :u", "u", UUID.fromString(who));
        assertEquals(90, a.post("/staff/clock", Map.of("id", id(), "in", false, "storeId", m.store)).ok().get("minutes").asInt());

        // Pronari shton dhe ndryshon orë; mbivendosja dhe e ardhmja nuk pranohen.
        var from = java.time.ZonedDateTime.now(ZONE).minusDays(40).withHour(8).withMinute(0).withSecond(0).withNano(0);
        var h = new HashMap<String, Object>(Map.of("id", id(), "userId", who, "storeId", m.store, "startedAt", from.toInstant().toString(), "endedAt", from.plusHours(8).toInstant().toString()));
        m.owner.post("/staff/hours", h).ok();
        m.owner.post("/staff/hours", h).ok();
        var bad = new HashMap<>(h);
        bad.put("id", id());
        m.owner.post("/staff/hours", bad).fails(409);
        bad.putAll(Map.of("startedAt", from.plusHours(9).toInstant().toString(), "endedAt", from.plusHours(8).toInstant().toString()));
        m.owner.post("/staff/hours", bad).fails(400);
        bad.putAll(Map.of("startedAt", java.time.Instant.now().toString(), "endedAt", java.time.Instant.now().plusSeconds(3600).toString()));
        m.owner.post("/staff/hours", bad).fails(400);
        bad.putAll(Map.of("startedAt", from.minusHours(30).toInstant().toString(), "endedAt", from.minusHours(1).toInstant().toString()));
        m.owner.post("/staff/hours", bad).fails(400);
        String old = from.toLocalDate().withDayOfMonth(1).toString();
        assertEquals(480, one(m.owner.get("/staff/pay?month=" + old).ok(), who).get("minutes").asInt());
        h.put("endedAt", from.plusMinutes(470).toInstant().toString());
        m.owner.put("/staff/hours/" + h.get("id"), h).ok();
        m.owner.put("/staff/" + who + "/pay", Map.of("kind", "hour", "amount", 3.5)).ok();
        eq("27.42", one(m.owner.get("/staff/pay?month=" + old).ok(), who).get("due").decimalValue()); // 7,8333 orë × 3,50

        m.owner.put("/staff/" + who + "/pay", Map.of("kind", "month", "amount", 500)).ok();
        var adv = new HashMap<String, Object>(Map.of("id", id(), "storeId", m.store, "category", "x", "amount", 100, "method", "till", "registerId", m.register, "staffId", who, "staffKind", "advance", "forMonth", month));
        m.owner.post("/expenses", adv).ok();
        m.owner.post("/expenses", adv).ok();
        eq("-50", m.expected());
        var row = one(m.owner.get("/staff/pay?month=" + month).ok(), who);
        eq("400", row.get("left").decimalValue());
        eq("100", row.get("advance").decimalValue());
        String day = LocalDate.now(ZONE).toString();
        var spent = m.owner.get("/expenses?from=" + day + "&to=" + day).ok().get(0);
        assertEquals("Pagat", spent.get("category").asString());
        assertTrue(spent.get("note").asString().startsWith("Paradhënie: arta"));
        eq("100", m.owner.get("/reports/finance?from=" + day + "&to=" + day).ok().get("expensesTotal").decimalValue());
        assertEquals(1, m.owner.get("/staff/" + who + "/hours?month=" + month).ok().get("payments").size());
        // Rrogat nuk i sheh dhe nuk i shënon askush pa të drejtën e vet.
        Client fin = m.staff("fin", List.of("expenses.manage", "staff.manage"));
        fin.get("/staff/pay?month=" + month).fails(403);
        assertTrue(fin.get("/expenses?from=" + day + "&to=" + day).ok().get(0).get("note").isNull());
        assertFalse(m.owner.get("/shifts/" + m.shift).ok().toString().contains("arta, "));
        assertTrue(m.owner.get("/audit?type=staff").ok().valueStream().noneMatch(x -> x.get("summary").asString().contains("500")));
        assertTrue(m.owner.get("/audit?type=expense").ok().valueStream().anyMatch(x -> x.get("summary").asString().startsWith("Paradhënie: arta")));
        adv.put("id", id());
        fin.post("/expenses", adv).fails(403);
        fin.call("DELETE", "/expenses/" + spent.get("id").asString(), null).fails(403);
        a.get("/staff/" + who + "/hours?month=" + month).fails(403);
        m.owner.put("/staff/" + who + "/pay", Map.of()).ok();
        assertNull(one(m.owner.get("/staff/pay?month=" + month).ok(), who).get("due"));
        m.owner.call("DELETE", "/staff/hours/" + h.get("id"), null).ok();
        assertEquals(0, one(m.owner.get("/staff/pay?month=" + old).ok(), who).get("minutes").asInt());
        new Market().owner.get("/staff/" + who + "/hours?month=" + month).fails(404);

        // Hyrja dhe dalja pa internet mbajnë orën e vërtetë.
        var now = java.time.Instant.now();
        a.queued(id(), now.minusSeconds(3000).toString(), "/staff/clock", Map.of("id", id(), "in", true, "storeId", m.store)).ok();
        assertEquals(40, a.queued(id(), now.minusSeconds(600).toString(), "/staff/clock", Map.of("id", id(), "in", false, "storeId", m.store)).ok().get("minutes").asInt());
    }
    private static JsonNode one(JsonNode list, String id) { return list.valueStream().filter(x -> x.get("id").asString().equals(id)).findFirst().orElseThrow(); }

    @Test
    void peopleArriveWithTheirDebtsAndCanBeUndone() {
        Market m = new Market();
        m.owner.post("/customers", Map.of("name", "Agim  Berisha")).ok();
        var rows = List.of(Map.of("name", "agim berisha", "debt", 5), Map.of("name", "Besa", "phone", "044 1", "debt", "12.5", "creditLimit", 50), Map.of("name", "Drita"), Map.of("name", "besa", "debt", 3));
        var r = m.owner.post("/people-import", Map.of("kind", "customers", "storeId", m.store, "rows", rows)).ok();
        assertEquals(2, r.get("created").asInt());
        assertEquals(2, r.get("skipped").asInt());
        eq("12.5", m.owner.get("/dashboard").ok().get("customerDebt").get("total").decimalValue());
        String besa = m.owner.get("/customers").ok().get(0).get("id").asString();
        m.owner.post("/customers/" + besa + "/payments", Map.of("id", id(), "amount", 2, "method", "bank")).ok();
        m.owner.post("/customers/" + besa + "/reminded", Map.of()).ok();
        assertFalse(m.owner.get("/customers/" + besa).ok().get("remindedAt").isNull());
        String day = LocalDate.now(ZONE).toString();
        eq("2", m.owner.get("/reports/saved?from=" + day + "&to=" + day).ok().get("collected").get("total").decimalValue());
        var undo = m.owner.post("/people-import/" + r.get("id").asString() + "/undo", Map.of()).ok();
        assertEquals(1, undo.get("removed").asInt());
        assertEquals(1, undo.get("kept").asInt());
        m.owner.post("/people-import/" + r.get("id").asString() + "/undo", Map.of()).fails(409);
        assertEquals(2, m.owner.get("/customers").ok().size());

        var s = m.owner.post("/people-import", Map.of("kind", "suppliers", "storeId", m.store, "rows", List.of(Map.of("name", "Firma A", "debt", 200, "taxNumber", "810000001"), Map.of("name", "Firma B", "debt", 70)))).ok();
        eq("270", s.get("debt").decimalValue());
        String a = null;
        for (JsonNode x : m.owner.get("/supply/suppliers").ok()) if (x.get("name").asString().equals("Firma A")) a = x.get("id").asString();
        eq("200", debt(m, a));
        // Borxhi i vjetër nuk është blerje e këtij muaji.
        eq("0", m.owner.get("/reports/finance?from=" + day + "&to=" + day).ok().get("purchases").get("total").decimalValue());
        assertEquals(0, m.owner.get("/supply/purchases?from=" + day + "&to=" + day).ok().size());
        eq("270", m.owner.get("/reports/week").ok().get("undated").decimalValue());
        m.owner.post("/supply/payments", Map.of("id", id(), "supplierId", a, "storeId", m.store, "amount", 50, "method", "bank")).ok();
        var back = m.owner.post("/people-import/" + s.get("id").asString() + "/undo", Map.of()).ok();
        assertEquals(1, back.get("removed").asInt());
        eq("150", m.owner.get("/dashboard").ok().get("supplierDebt").get("total").decimalValue());
        m.owner.get("/people-import?kind=suppliers").ok();
        m.owner.get("/people-import?kind=users").fails(400);
        Client c = m.staff("kli", List.of("customers.manage"));
        c.post("/people-import", Map.of("kind", "suppliers", "storeId", m.store, "rows", List.of(Map.of("name", "X")))).fails(403);
        c.post("/people-import", Map.of("kind", "customers", "storeId", m.store, "rows", List.of(Map.of("name", " ")))).fails(400);
        new Market().owner.post("/people-import/" + s.get("id").asString() + "/undo", Map.of()).fails(404);
    }

    /** Qelizat e fletës së parë: «B4» → vlera, dhe formula kur ka. */
    private Map<String, String> cells(Client c, String path) throws Exception { return cells(c, path, 1); }
    private Map<String, String> cells(Client c, String path, int sheet) throws Exception {
        var r = http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Authorization", "Bearer " + c.token).build(), HttpResponse.BodyHandlers.ofByteArray());
        assertEquals(200, r.statusCode(), () -> new String(r.body()));
        var out = new HashMap<String, String>();
        try (var zip = new java.util.zip.ZipInputStream(new java.io.ByteArrayInputStream(r.body()))) {
            for (var e = zip.getNextEntry(); e != null; e = zip.getNextEntry()) {
                assertNotEquals("xl/calcChain.xml", e.getName());
                if (!e.getName().endsWith(".xml") && !e.getName().endsWith(".rels")) continue;
                var doc = javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(new java.io.ByteArrayInputStream(zip.readAllBytes()));
                if (!e.getName().equals("xl/worksheets/sheet" + sheet + ".xml")) continue;
                var l = doc.getElementsByTagName("c");
                for (int i = 0; i < l.getLength(); i++) {
                    var x = (org.w3c.dom.Element) l.item(i);
                    var v = x.getElementsByTagName(x.getAttribute("t").equals("inlineStr") ? "t" : "v");
                    if (v.getLength() > 0) out.put(x.getAttribute("r"), v.item(0).getTextContent());
                    if (x.getElementsByTagName("f").getLength() > 0) out.put("f:" + x.getAttribute("r"), x.getElementsByTagName("f").item(0).getTextContent());
                }
            }
        }
        return out;
    }

    @Test
    void theEdiBooksFillTheOfficialSample() throws Exception {
        Market m = new Market();
        LocalDate now = LocalDate.now(ZONE);
        String month = now.withDayOfMonth(1).toString(), day = java.time.format.DateTimeFormatter.ofPattern("dd.MM.yyyy").format(now);
        var empty = cells(m.owner, "/reports/edi?book=purchases&month=" + month);
        assertEquals("0", empty.get("E4"));
        assertEquals("0", empty.get("AC4"));
        String bread = m.owner.post("/products", Map.of("name", "Bukë", "unit", "copë", "salePrice", 1.08, "costPrice", 0.54, "vatRate", 8, "storeId", m.store, "initialStock", 100)).ok().get("id").asString();
        String news = m.owner.post("/products", Map.of("name", "Gazeta", "unit", "copë", "salePrice", 1, "costPrice", 0.5, "vatRate", 0, "storeId", m.store, "initialStock", 100)).ok().get("id").asString();
        var sale = m.sale("1", "1.18", "cash", "1.18");
        sale.put("items", List.of(Map.of("productId", m.product, "qty", 10, "unitPrice", 1.18), Map.of("productId", bread, "qty", 5, "unitPrice", 1.08), Map.of("productId", news, "qty", 3, "unitPrice", 1)));
        sale.put("payments", List.of(Map.of("method", "cash", "amount", "20.20")));
        m.owner.post("/sales", sale).ok();
        String vat = supplier(m, "Me TVSH <&>", "taxNumber", "810000001", "vatNumber", "330000001"), plain = supplier(m, "Pa TVSH", "taxNumber", "123");
        var b = bill(m, vat, m.product, 1, 1, "invoiceNumber", "F-1");
        b.put("items", List.of(Map.of("productId", m.product, "qty", 10, "unitCost", "1.18"), Map.of("productId", bread, "qty", 10, "unitCost", "0.54")));
        m.owner.post("/supply/purchases", b).ok();
        m.owner.post("/supply/purchases", bill(m, plain, m.product, 2, "1.18")).ok();
        m.owner.post("/supply/returns", Map.of("id", id(), "storeId", m.store, "supplierId", vat, "items", List.of(Map.of("productId", m.product, "qty", 5, "unitCost", "1.18")), "fromDebt", "5.90")).ok();

        var s = cells(m.owner, "/reports/edi?book=sales&month=" + month);
        assertEquals("[12]", heads("libri-i-shitjes", "M3"));
        assertEquals(day, s.get("B4"));
        assertEquals("1", s.get("E4"));
        eq("3.00", new BigDecimal(s.get("G4")));
        eq("10.00", new BigDecimal(s.get("M4")));
        eq("5.00", new BigDecimal(s.get("S4")));
        assertEquals("(M4+N4+O4+P4+Q4)*18%", s.get("f:R4"));
        eq("2.20", new BigDecimal(s.get("X4"))); // 1,80 + 0,40
        assertEquals("810000001", s.get("E5"));
        eq("5.00", new BigDecimal(s.get("N5")));
        assertEquals("R5+W5", s.get("f:X5"));
        assertNull(s.get("A6"));

        var p = cells(m.owner, "/reports/edi?book=purchases&month=" + month);
        assertEquals("Me TVSH <&>", p.get("D4"));
        assertEquals("F-1", p.get("C4"));
        assertEquals("330000001", p.get("F4"));
        eq("10.00", new BigDecimal(p.get("M4")));
        eq("5.00", new BigDecimal(p.get("V4")));
        eq("2.20", new BigDecimal(p.get("AC4")));
        eq("2.36", new BigDecimal(p.get("G5"))); // pa numër TVSH-je: pa të drejtë zbritjeje
        assertNull(p.get("M5"));

        var check = m.owner.get("/reports/edi/check?month=" + month).ok();
        assertEquals(2, check.get("sales").asInt());
        assertEquals(2, check.get("purchases").asInt());
        assertTrue(check.get("problems").toString().contains("numri fiskal nuk është i rregullt"));
        m.product("I huaj", "2", "1", "5");
        db.exec("update sale_items set vat_rate = 20 where sale_id = :s and vat_rate = 18", "s", UUID.fromString((String) sale.get("id")));
        m.owner.get("/reports/edi/check?month=" + month).fails(409);
        m.owner.get("/reports/edi?book=x&month=" + month).fails(400);
        db.exec("update businesses set vat_registered = false where id = :b", "b", UUID.fromString(m.businessId));
        m.owner.get("/reports/edi/check?month=" + month).fails(409);
    }

    private String heads(String file, String cell) throws Exception {
        try (var z = new java.util.zip.ZipInputStream(getClass().getResourceAsStream("/edi/" + file + ".xlsx"))) {
            String shared = "", sheet = "";
            for (var e = z.getNextEntry(); e != null; e = z.getNextEntry()) {
                if (e.getName().equals("xl/sharedStrings.xml")) shared = new String(z.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
                if (e.getName().equals("xl/worksheets/sheet1.xml")) sheet = new String(z.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
            }
            var x = java.util.regex.Pattern.compile("<c r=\"" + cell + "\"[^>]*><v>(\\d+)</v>").matcher(sheet);
            assertTrue(x.find());
            var all = java.util.regex.Pattern.compile("<si>.*?</si>", java.util.regex.Pattern.DOTALL).matcher(shared).results().map(r -> r.group().replaceAll("<[^>]+>", "")).toList();
            return all.get(Integer.parseInt(x.group(1)));
        }
    }

    /** Kopja e marketit i mban edhe pjesët e reja, dhe hapet në një server tjetër. */
    @Test
    void theNewPartsSurviveTheMarketCopy() throws Exception {
        for (String t : List.of("recurring_expenses", "recurring_skips", "supplier_returns", "supplier_return_items", "work_hours", "staff_pay", "invoices", "invoice_sales", "proformas", "doc_counters")) assertTrue(com.marketetos.copy.CopyTables.kept().contains(t), t);
        var l = com.marketetos.copy.CopyTables.kept();
        assertTrue(l.indexOf("recurring_expenses") < l.indexOf("expenses") && l.indexOf("supplier_returns") < l.indexOf("supplier_return_items"));
    }

    /** Përgjigje që ATK-ja nuk do t'i jepte kurrë vetë, por që i jep rrjeti mes nesh dhe saj. */
    @Test
    void theTaxOfficeAnswersStrangelyAndNoCouponIsLostOrFalselyAccepted() throws Exception {
        try (var f = new Fiscal("test")) {
            record Case(int status, String answer, String expected) {}
            for (var c : List.of(new Case(200, "<html>Hyni në Wi-Fi</html>", "pending"), new Case(200, "", "pending"), new Case(200, "[]", "pending"), new Case(200, "\"ok\"", "pending"), new Case(302, "", "pending"),
                    new Case(403, "<html>Forbidden</html>", "pending"), new Case(429, "{\"error\":\"slow down\"}", "pending"), new Case(500, "{\"error\":\"db\"}", "pending"), new Case(503, "<html>Maintenance</html>", "pending"),
                    new Case(200, "{\"error\":\"wrong\"}", "pending"), new Case(400, "{\"error\":\"invalid branch\"}", "failed"), new Case(404, "{\"error\":\"unknown pos\"}", "failed"), new Case(200, "{\"message\":\"ok\"}", "sent"))) {
                f.sender.wake("test");
                f.status = c.status();
                f.answer = c.answer();
                var s = f.sale("test");
                f.m.owner.post("/sales", s).ok();
                assertEquals(c.expected(), f.send(s).get("status").asString(), c.toString());
                // Lidhja kthehet: kuponi që priste pranohet një herë.
                f.sender.wake("test");
                f.status = 200;
                f.answer = "{\"transaction_id\":5}";
                db.exec("update fiscal_coupons set created_at = created_at - interval '1 minute', next_try = now() where status = 'pending'");
                f.sender.send();
                assertEquals(c.expected().equals("failed") ? "failed" : "sent", f.m.owner.get("/sales/" + s.get("id")).ok().get("coupons").get(0).get("status").asString(), c.toString());
            }
        }
        // Kokat vijnë, trupi ndalet në mes: as arka, as puna në prapavijë nuk mbeten duke pritur.
        try (var f = new Fiscal("test")) {
            f.atk.removeContext("/pos/coupon");
            f.atk.createContext("/pos/coupon", x -> {
                x.getRequestBody().readAllBytes();
                x.sendResponseHeaders(200, 500);
                x.getResponseBody().write("{\"tran".getBytes());
                x.getResponseBody().flush();
                try { Thread.sleep(25_000); } catch (InterruptedException e) { }
                x.close();
            });
            var s = f.sale("test");
            f.m.owner.post("/sales", s).ok();
            long t = System.currentTimeMillis();
            assertEquals("pending", f.send(s).get("status").asString());
            assertTrue(System.currentTimeMillis() - t < 7000);
        }
    }

    @Test
    void aCouponThatDidNotComeOutIsStillTheOriginal() throws Exception {
        try (var f = new Fiscal("test")) {
            var s = f.sale("test");
            f.m.owner.post("/sales", s).ok();
            f.send(s);
            String c = "/fiscal/coupons/" + ((Map<?, ?>) s.get("fiscal")).get("id") + "/printed";
            java.util.function.Supplier<Boolean> printed = () -> f.m.owner.get("/sales/" + s.get("id")).ok().get("coupons").get(0).get("printed").asBoolean();
            assertTrue(printed.get());
            f.m.owner.post(c, Map.of("printed", false)).ok();
            assertFalse(printed.get());
            f.m.owner.post(c, null).ok(); // aplikacioni i vjetër, pa trup
            assertTrue(printed.get());
        }
    }

    /** Shumë punëtorë njëherësh mbi të njëjtat produkte dhe të njëjtin distributor: asgjë nuk bllokohet dhe çdo shumë del. */
    @Test
    void everythingAtTheSameTimeStillAddsUp() throws Exception {
        Market m = new Market();
        String s = supplier(m, "Dyndja");
        var goods = List.of(m.product, m.product("B", "3", "1", "500"), m.product("C", "5", "2", "500"));
        m.owner.post("/supply/purchases", bill(m, s, goods.get(0), 500, 1)).ok();
        var bad = new java.util.concurrent.ConcurrentLinkedQueue<String>();
        var sold = new java.util.concurrent.atomic.AtomicInteger();
        try (var pool = Executors.newFixedThreadPool(12)) {
            for (int i = 0; i < 240; i++) {
                int n = i;
                pool.submit(() -> {
                    var r = new Random(n);
                    String p = goods.get(r.nextInt(3)), q = goods.get(r.nextInt(3));
                    Res x = switch (n % 6) {
                        case 0 -> { var b = bill(m, s, p, 3, 1, "paidNow", 1, "payMethod", "till", "registerId", m.register); b.put("items", List.of(Map.of("productId", p, "qty", 2, "unitCost", 1), Map.of("productId", q, "qty", 1, "unitCost", "1.5"))); yield m.owner.post("/supply/purchases", b); }
                        case 1 -> m.owner.post("/supply/returns", Map.of("id", id(), "storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", q, "qty", 1, "unitCost", 1), Map.of("productId", p, "qty", 1, "unitCost", 1)), "fromDebt", 1, "method", "till", "registerId", m.register));
                        case 2 -> m.owner.post("/supply/payments", Map.of("id", id(), "supplierId", s, "storeId", m.store, "amount", "0.50", "method", "till", "registerId", m.register));
                        case 3 -> m.owner.post("/stock/adjust", Map.of("storeId", m.store, "productId", p, "type", "waste", "qty", 1));
                        case 4 -> { m.owner.get("/dashboard"); yield m.owner.get("/stock/today?storeId=" + m.store); }
                        default -> {
                            var sale = m.sale("1", "3", "cash", "6");
                            sale.put("items", List.of(Map.of("productId", p, "qty", 1, "unitPrice", 3), Map.of("productId", q, "qty", 1, "unitPrice", 3)));
                            sold.incrementAndGet();
                            yield m.owner.post("/sales", sale);
                        }
                    };
                    if (x.status() != 200) bad.add(n + ": " + x);
                });
            }
        }
        assertEquals(List.of(), List.copyOf(bad));
        for (String p : goods) {
            var r = db.one("select k.qty, (select sum(qty) from stock_movements x where x.product_id = k.product_id) as moved from stock k where k.product_id = :p", "p", UUID.fromString(p));
            eq(r.num("moved").toPlainString(), r.num("qty"));
        }
        // 40 kthime nga 1 € borxh + 1 € në arkë, 40 pagesa 0,50, 40 pranime me 3,50 ku 1 € paguhet nga arka.
        eq(new BigDecimal("500").add(new BigDecimal("3.50").multiply(new BigDecimal(40))).subtract(new BigDecimal(40 + 40 + 20)).toPlainString(), debt(m, s));
        eq(new BigDecimal(50 + sold.get() * 6 + 40 - 40 - 20).toPlainString(), m.expected());
        eq(m.owner.get("/supply/suppliers/" + s).ok().get("payments").valueStream().map(x -> x.get("amount").decimalValue()).reduce(BigDecimal.ZERO, BigDecimal::add).toPlainString(), new BigDecimal(100));
    }

    /** Muajt e shpenzimeve kundrejt një llogarie të pavarur, me vit të brishtë, data 29–31 dhe çdo ritëm. */
    @Test
    void repeatingMonthsMatchAnIndependentCalendar() {
        Market m = new Market();
        var r = new Random(7);
        var stores = new UUID[]{UUID.fromString(m.store)};
        UUID user = UUID.fromString(m.owner.get("/auth/me").ok().get("id").asString()), biz = UUID.fromString(m.businessId);
        for (int i = 0; i < 60; i++) {
            LocalDate start = LocalDate.of(2027, 1, 1).plusDays(r.nextInt(500)), until = start.plusDays(r.nextInt(900));
            int day = i % 3 == 0 ? 29 + r.nextInt(3) : 1 + r.nextInt(31), every = new int[]{1, 2, 3, 6, 12}[r.nextInt(5)];
            db.exec("insert into recurring_expenses (id, business_id, store_id, category, amount, day, every, starts_on, user_id) values (:id, :b, :s, 'x', 1, :d, :e, :f, :u)", "id", UUID.randomUUID(), "b", biz, "s", stores[0], "d", day, "e", every, "f", start, "u", user);
            var want = new ArrayList<String>();
            for (var ym = java.time.YearMonth.from(start); !ym.atDay(1).isAfter(until); ym = ym.plusMonths(every)) {
                LocalDate due = ym.atDay(Math.min(day, ym.lengthOfMonth()));
                if (!due.isBefore(start) && !due.isAfter(until)) want.add(due.toString());
            }
            var got = db.list(due() + " order by due", "stores", stores, "until", until).stream().map(x -> x.get("due").toString()).toList();
            assertEquals(want, got, start + " → " + until + ", dita " + day + ", çdo " + every);
            db.exec("delete from recurring_expenses where business_id = :b", "b", biz);
        }
    }
    private static String due() {
        try {
            var f = Class.forName("com.marketetos.finance.ExpenseController").getDeclaredField("DUE");
            f.setAccessible(true);
            return (String) f.get(null);
        } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
    }

    /** Pikat e serverit që provat e tjera nuk i thërrasin drejtpërdrejt. */
    @Test
    void theRemainingWritesDoWhatTheySay() throws Exception {
        Market m = new Market();
        String cat = m.owner.post("/categories", Map.of("name", "A")).ok().get("id").asString();
        m.owner.put("/categories/" + cat, Map.of("name", "B")).ok();
        assertEquals("B", m.owner.get("/categories").ok().valueStream().filter(c -> c.get("id").asString().equals(cat)).findFirst().orElseThrow().get("name").asString());
        new Market().owner.put("/categories/" + cat, Map.of("name", "C")).fails(404);
        m.owner.call("DELETE", "/categories/" + cat, null).ok();
        assertTrue(m.owner.get("/categories").ok().valueStream().noneMatch(c -> c.get("id").asString().equals(cat)));

        m.owner.put("/settings/stores/" + m.store, Map.of("name", "Qendra", "address", "Rr. 1", "phone", "", "active", true)).ok();
        assertEquals("Qendra", m.owner.get("/settings/stores").ok().get(0).get("name").asString());
        String till = m.owner.post("/settings/registers", Map.of("name", "Arka 2", "storeId", m.store, "active", true)).ok().get("id").asString();
        m.owner.put("/settings/registers/" + till, Map.of("name", "Arka B", "storeId", m.store, "active", false)).ok();
        assertTrue(m.owner.get("/pos/catalog?storeId=" + m.store).ok().get("registers").valueStream().noneMatch(r -> r.get("id").asString().equals(till)));

        String role = m.owner.post("/staff/roles", Map.of("name", "R", "permissions", List.of("pos.sell"))).ok().get("id").asString();
        m.owner.put("/staff/roles/" + role, Map.of("name", "R2", "permissions", List.of("pos.sell", "pos.credit"))).ok();
        m.owner.put("/staff/roles/" + role, Map.of("name", "R2", "permissions", List.of("nuk.ka"))).fails(400);
        m.owner.call("DELETE", "/staff/roles/" + role, null).ok();
        m.owner.call("DELETE", "/staff/roles/" + role, null).fails(404);

        String s = supplier(m, "K");
        m.owner.put("/supply/suppliers/" + s + "/catalog", Map.of("productId", m.product, "price", 1.5)).ok();
        m.owner.put("/supply/suppliers/" + s + "/catalog", Map.of("productId", m.product, "price", 1.25)).ok();
        eq("1.25", m.owner.get("/supply/suppliers/" + s).ok().get("catalog").get(0).get("price").decimalValue());
        m.owner.call("DELETE", "/supply/suppliers/" + s + "/catalog/" + m.product, null).ok();
        m.owner.call("DELETE", "/supply/suppliers/" + s + "/catalog/" + m.product, null).fails(404);

        admin().get("/admin/backups").ok();
        m.owner.get("/admin/backups").fails(403);
        Client c = m.staff("dal", List.of("pos.sell"));
        c.post("/auth/logout", Map.of()).ok();
        c.get("/auth/me").fails(401);

        try (var f = new Fiscal("test")) {
            assertEquals("K1", f.m.owner.post("/fiscal/registers/" + f.m.register + "/verify", Map.of("pos", 1)).ok().get("verificationCode").asString());
            f.status = 400;
            f.answer = "{\"error\":\"x\"}";
            var sale = f.sale("test");
            f.m.owner.post("/sales", sale).ok();
            assertEquals("failed", f.send(sale).get("status").asString());
            f.status = 200;
            f.answer = "{\"transaction_id\":9}";
            f.m.owner.post("/fiscal/coupons/" + ((Map<?, ?>) sale.get("fiscal")).get("id") + "/retry", null).ok();
            assertEquals("sent", f.send(sale).get("status").asString());
        }
    }

    /* ── Fatura tatimore (docs/FATURA-TATIMORE.md) ── */
    private static final String NUI = "811111111";
    /** Market gati për fatura: NUI, adresa dhe numri i TVSH-së; dy produkte me 18% dhe 8%. */
    private Market invoicing() {
        Market m = new Market();
        m.owner.put("/settings/business", Map.of("name", "Market Demo", "taxNumber", "810000000", "address", "Rr. A 1, Prishtinë", "phone", "044", "vatRegistered", true, "defaultVat", 18, "receiptFooter", "", "expiryAlertDays", 14)).ok();
        m.owner.put("/settings/invoice", Map.of("legalName", "Market Demo SH.P.K.", "vatNumber", "330000000", "bankName", "Banka", "bankAccount", "1234")).ok();
        return m;
    }
    private String buyer(Client c, String name, String nui, Object... more) {
        var b = new HashMap<String, Object>(Map.of("id", id(), "name", name, "taxNumber", nui, "address", "Rr. B 2, Prizren"));
        for (int i = 0; i < more.length; i += 2) b.put((String) more[i], more[i + 1]);
        return c.post("/pos/buyers", b).ok().get("id").asString();
    }
    private Map<String, Object> docSale(Market m, String doc, String customer, String method, Object qty, String price, String total) {
        var s = m.sale("1", price, method, total);
        s.put("items", List.of(Map.of("productId", m.product, "qty", qty, "unitPrice", price)));
        s.put("customerId", customer);
        s.put("doc", doc);
        return s;
    }
    private static String saleId(Map<String, Object> s) { return (String) s.get("id"); }

    @Test
    void aBusinessGetsATaxInvoiceWithEverythingTheLawAsks() {
        Market m = new Market();
        Client cashier = m.staff("ark", List.of("pos.sell"));
        // Punëtori e krijon biznesin në arkë; NUI i gabuar dhe fushat bosh refuzohen.
        for (var bad : List.of(Map.of("id", id(), "name", "K", "taxNumber", "123", "address", "x"), Map.of("id", id(), "name", "K", "taxNumber", NUI, "address", " "), Map.of("id", id(), "name", " ", "taxNumber", NUI, "address", "x"), Map.of("id", id(), "name", "K", "taxNumber", NUI, "address", "x", "vatNumber", "9")))
            cashier.post("/pos/buyers", bad).fails(400);
        String k = buyer(cashier, "Kafe Bora", "81 111 1111");
        assertEquals(k, buyer(cashier, "Emër tjetër", NUI, "vatNumber", "331111111", "phone", "044")); // i njëjti NUI = i njëjti biznes
        var c = m.owner.get("/customers/" + k).ok();
        assertEquals("Kafe Bora", c.get("name").asString());
        assertEquals("331111111", c.get("vatNumber").asString());
        eq("0", c.get("creditLimit").decimalValue());
        assertEquals(k, buyer(cashier, "x", NUI, "vatNumber", "332222222")); // çka është shkruar nuk ndryshohet nga arka
        assertEquals("331111111", m.owner.get("/customers/" + k).ok().get("vatNumber").asString());
        cashier.get("/customers/" + k).fails(403);

        // Marketi pa të dhënat e veta nuk lëshon faturë, dhe shitja nuk ruhet përgjysmë.
        var sale = docSale(m, "invoice", k, "cash", 2, "1.99", "3.98");
        assertTrue(cashier.post("/sales", sale).fails(409).body().toString().contains("mungon"));
        eq("10", m.stock());
        m.owner.put("/settings/business", Map.of("name", "Demo", "taxNumber", "810000000", "address", "Rr. A 1", "vatRegistered", true, "defaultVat", 18, "receiptFooter", "", "expiryAlertDays", 14)).ok();
        m.owner.put("/settings/invoice", Map.of("vatNumber", "123")).fails(400);
        m.owner.put("/settings/invoice", Map.of("legalName", "Demo SH.P.K.", "vatNumber", "330000000", "bankName", "B", "bankAccount", "1")).ok();
        cashier.put("/settings/invoice", Map.of("vatNumber", "330000001")).fails(403);

        var r = cashier.post("/sales", sale).ok();
        int year = LocalDate.now(ZONE).getYear();
        assertEquals(year + "-00001", r.get("invoice").get("number").asString());
        assertEquals(year + "-00001", cashier.post("/sales", sale).ok().get("invoice").get("number").asString()); // dërguar dy herë
        String inv = r.get("invoice").get("id").asString();
        var d = cashier.get("/invoices/" + inv).ok().get("doc");
        assertEquals("Demo SH.P.K.|810000000|330000000|Rr. A 1", String.join("|", d.at("/seller/name").asString(), d.at("/seller/taxNumber").asString(), d.at("/seller/vatNumber").asString(), d.at("/seller/address").asString()));
        assertEquals("Kafe Bora|811111111|331111111|Rr. B 2, Prizren", String.join("|", d.at("/buyer/name").asString(), d.at("/buyer/taxNumber").asString(), d.at("/buyer/vatNumber").asString(), d.at("/buyer/address").asString()));
        assertEquals(LocalDate.now(ZONE).toString(), d.get("issued").asString());
        assertEquals(LocalDate.now(ZONE).toString(), d.get("supplied").asString());
        assertFalse(d.has("due"));
        var l = d.get("lines").get(0);
        eq("1.6864", l.get("price").decimalValue());
        eq("3.37", l.get("net").decimalValue());
        eq("0.61", l.get("vat").decimalValue());
        eq("3.98", d.get("total").decimalValue());
        eq("3.37", d.get("rates").get(0).get("net").decimalValue());

        // Fatura mbetet siç ishte edhe kur klienti ndryshon.
        m.owner.put("/customers/" + k, Map.of("name", "Emri i ri", "address", "Tjetër")).ok();
        assertEquals("Kafe Bora", m.owner.get("/invoices/" + inv).ok().at("/doc/buyer/name").asString());
        // Askush tjetër nuk e sheh: as tjetër arkëtar, as tjetër market.
        m.staff("tjeter", List.of("pos.sell")).get("/invoices/" + inv).fails(403);
        new Market().owner.get("/invoices/" + inv).fails(404);
        assertEquals("invoice", cashier.get("/sales/" + saleId(sale)).ok().get("invoices").get(0).get("kind").asString());
        assertEquals(1, m.owner.get("/sales?q=" + year + "-00001").ok().get("rows").size());
        assertEquals(1, m.owner.get("/sales?status=invoiced").ok().get("rows").size());

        // Kthimi: notë krediti me numër të radhës, vlera me minus dhe numrin e faturës së parë.
        String item = m.owner.get("/sales/" + saleId(sale)).ok().get("items").get(0).get("id").asString();
        m.owner.post("/sales/" + saleId(sale) + "/return", Map.of("id", id(), "registerId", m.register, "reason", "I prishur", "method", "cash", "restock", true, "items", List.of(Map.of("saleItemId", item, "qty", 1)))).ok();
        var docs = m.owner.get("/sales/" + saleId(sale)).ok().get("invoices");
        assertEquals("credit", docs.get(1).get("kind").asString());
        var n = m.owner.get("/invoices/" + docs.get(1).get("id").asString()).ok().get("doc");
        assertEquals(year + "-00002", n.get("number").asString());
        assertEquals(year + "-00001", n.at("/reference/number").asString());
        assertEquals("I prishur", n.get("reason").asString());
        eq("-1.99", n.get("total").decimalValue());
        eq("-1", n.get("lines").get(0).get("qty").decimalValue());
        assertEquals("Kafe Bora", n.at("/buyer/name").asString()); // si te fatura e parë

        // Anulimi i tërë: edhe ai me notë krediti.
        var second = docSale(m, "invoice", k, "card", 1, "1.99", "1.99");
        m.owner.post("/sales", second).ok();
        m.owner.post("/sales/" + saleId(second) + "/void", Map.of("reason", "Gabim")).ok();
        var v = m.owner.get("/sales/" + saleId(second)).ok().get("invoices");
        assertEquals(year + "-00004", v.get(1).get("number").asString());
        eq("-1.99", v.get(1).get("total").decimalValue());
        // Databaza vetë nuk e lejon ndryshimin e një fature.
        assertEquals(0, db.list("select 1 as x from information_schema.role_table_grants where grantee = 'app_tenant' and table_name in ('invoices', 'invoice_sales') and privilege_type in ('UPDATE', 'DELETE')").size());
    }

    @Test
    void wrongInvoicesAreRefusedAndLateOnesAreNotLost() throws Exception {
        Market m = invoicing();
        String k = buyer(m.owner, "K", NUI);
        String dear = m.product("Kafe", "10", "6", "100");
        var big = docSale(m, "invoice", k, "cash", 1, "10", "310");
        big.put("items", List.of(Map.of("productId", dear, "qty", 31, "unitPrice", 10)));
        assertTrue(m.owner.post("/sales", big).fails(409).body().toString().contains("300 €"));
        big.put("payments", List.of(Map.of("method", "cash", "amount", 100), Map.of("method", "card", "amount", 210))); // as me pjesë
        m.owner.post("/sales", big).fails(409);
        big.put("payments", List.of(Map.of("method", "card", "amount", 310)));
        m.owner.post("/sales", big).ok();
        String item = m.owner.get("/sales/" + saleId(big)).ok().get("items").get(0).get("id").asString();
        var back = new HashMap<String, Object>(Map.of("id", id(), "registerId", m.register, "reason", "x", "method", "cash", "restock", true, "items", List.of(Map.of("saleItemId", item, "qty", 31))));
        m.owner.post("/sales/" + saleId(big) + "/return", back).fails(409);
        back.put("method", "card");
        m.owner.post("/sales/" + saleId(big) + "/return", back).ok();

        var none = docSale(m, "invoice", k, "cash", 1, "1.99", "1.99");
        none.remove("customerId");
        m.owner.post("/sales", none).fails(400);
        m.owner.post("/sales", docSale(m, "tjeter", k, "cash", 1, "1.99", "1.99")).fails(400);
        m.owner.post("/sales", docSale(m, "monthly", k, "cash", 1, "1.99", "1.99")).fails(400);
        m.owner.post("/sales", docSale(m, "invoice", new Market().product, "cash", 1, "1.99", "1.99")).fails(404); // klient i panjohur

        // Pa internet: shitja hyn edhe kur biznesit i mungon adresa, dhe pret faturën.
        String half = m.owner.post("/customers", Map.of("name", "Gjysmë", "company", true, "taxNumber", "812222222")).ok().get("id").asString();
        m.owner.post("/sales", docSale(m, "invoice", half, "cash", 1, "1.99", "1.99")).fails(409);
        var late = docSale(m, "invoice", half, "cash", 1, "1.99", "1.99");
        late.put("offline", true);
        late.put("soldAt", java.time.Instant.now().minusSeconds(600).toString());
        assertFalse(m.owner.post("/sales", late).ok().has("invoice"));
        var w = m.owner.get("/invoices/waiting").ok();
        assertEquals("Gjysmë", w.get(0).get("name").asString());
        assertTrue(w.get(0).get("problem").asString().contains("adresa"));
        m.owner.post("/invoices/sales/" + saleId(late), Map.of("customerId", half)).fails(409);
        m.owner.put("/customers/" + half, Map.of("name", "Gjysmë", "address", "Rr. C")).ok();
        m.owner.post("/invoices/sales/" + saleId(late), Map.of("customerId", k)).fails(409); // i takon një tjetri
        m.owner.post("/invoices/sales/" + saleId(late), Map.of("customerId", half)).ok();
        m.owner.post("/invoices/sales/" + saleId(late), Map.of("customerId", half)).fails(409); // një herë
        assertEquals(0, m.owner.get("/invoices/waiting").ok().size());

        // Biznesi e kërkon më vonë: deri më 14 të muajit tjetër.
        var plain = m.sale("1", "1.99", "cash", "1.99");
        m.owner.post("/sales", plain).ok();
        m.owner.post("/invoices/sales/" + saleId(plain), Map.of("customerId", k)).ok();
        var old = m.sale("1", "1.99", "cash", "1.99");
        m.owner.post("/sales", old).ok();
        db.exec("update sales set sold_at = now() - interval '50 days' where id = :i", "i", UUID.fromString(saleId(old)));
        assertTrue(m.owner.post("/invoices/sales/" + saleId(old), Map.of("customerId", k)).fails(409).body().toString().contains("Afati"));
        assertEquals(LocalDate.of(2027, 1, 14), com.marketetos.invoices.InvoiceService.deadline(LocalDate.of(2026, 12, 31)));
        // Numrat pa vrima, edhe pas refuzimeve.
        var seq = db.list("select seq from invoices where business_id = :b order by seq", "b", UUID.fromString(m.businessId)).stream().map(x -> (int) x.lng("seq")).toList();
        assertEquals(java.util.stream.IntStream.rangeClosed(1, seq.size()).boxed().toList(), seq);
    }

    @Test
    void theOldAppDoesNotEraseTheBusinessData() {
        Market m = invoicing();
        String k = buyer(m.owner, "K", NUI, "vatNumber", "331111111");
        m.owner.put("/customers/" + k, Map.of("name", "K2", "phone", "044", "creditLimit", 50)).ok(); // 1.8.0 nuk i dërgon fushat e reja
        var c = m.owner.get("/customers/" + k).ok();
        assertEquals("811111111 331111111 Rr. B 2, Prizren true", c.get("taxNumber").asString() + " " + c.get("vatNumber").asString() + " " + c.get("address").asString() + " " + c.get("company").asBoolean());
        m.owner.put("/customers/" + k, Map.of("name", "K2", "vatNumber", "")).ok();
        assertTrue(m.owner.get("/customers/" + k).ok().get("vatNumber").isNull());
        m.owner.put("/customers/" + k, Map.of("name", "K2", "email", "jo")).fails(400);
        m.owner.post("/customers", Map.of("name", "Dytë", "company", true, "taxNumber", NUI)).fails(409);
        m.owner.post("/customers", Map.of("name", "Pa NUI", "company", true)).fails(400);
        // Edhe cilësimet e biznesit nga aplikacioni i vjetër e lënë bankën.
        m.owner.put("/settings/business", Map.of("name", "X", "taxNumber", "810000000", "address", "A", "vatRegistered", true, "defaultVat", 18, "receiptFooter", "", "expiryAlertDays", 14)).ok();
        assertEquals("1234", m.owner.get("/auth/me").ok().get("business").get("bankAccount").asString());
        // Pa të drejtën për borxh arka i sheh bizneset, por jo personat dhe as borxhin.
        m.owner.post("/customers", Map.of("name", "Person", "openingDebt", 5)).ok();
        var seen = m.staff("ark", List.of("pos.sell")).get("/pos/catalog?storeId=" + m.store).ok().get("customers");
        assertEquals(1, seen.size());
        assertFalse(seen.get(0).has("balance") || seen.get(0).has("creditLimit"));
        assertEquals(2, m.owner.get("/pos/catalog?storeId=" + m.store).ok().get("customers").size());
        // Klienti i zakonshëm bëhet biznes kur i plotësohen të dhënat në arkë.
        String person = m.owner.post("/customers", Map.of("name", "Restorant", "phone", "045")).ok().get("id").asString();
        assertEquals(person, buyer(m.owner, "Restorant", "812222222", "customerId", person));
        assertTrue(m.owner.get("/customers/" + person).ok().get("company").asBoolean());
    }

    @Test
    void theMonthlyInvoiceGathersTheDeliveriesAndTheBookAddsUp() throws Exception {
        Market m = invoicing();
        String milk = m.owner.post("/products", Map.of("name", "Qumësht 8", "unit", "copë", "salePrice", 1.08, "costPrice", 0.5, "vatRate", 8, "storeId", m.store, "initialStock", 1000)).ok().get("id").asString();
        String k = buyer(m.owner, "Kafe", NUI, "vatNumber", "331111111"), h = buyer(m.owner, "Hotel", "812222222");
        var ids = new ArrayList<String>();
        for (int i = 1; i <= 3; i++) {
            var s = docSale(m, "monthly", k, "credit", 1, "1.99", "x");
            s.put("items", List.of(Map.of("productId", m.product, "qty", i, "unitPrice", "1.99"), Map.of("productId", milk, "qty", 5 * i, "unitPrice", "1.08")));
            s.put("payments", List.of(Map.of("method", "credit", "amount", new BigDecimal("1.99").add(new BigDecimal("5.40")).multiply(BigDecimal.valueOf(i)))));
            var r = m.owner.post("/sales", s).ok();
            assertEquals("D-" + LocalDate.now(ZONE).getYear() + "-0000" + i, r.get("deliveryNo").asString());
            assertFalse(r.has("invoice"));
            ids.add(saleId(s));
        }
        m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).ok(); // shitje e zakonshme: qarkullimi ditor
        m.owner.post("/sales", docSale(m, "invoice", h, "card", 1, "1.99", "1.99")).ok();
        // Një fletëdërgesë kthehet pjesërisht para faturës.
        String item = m.owner.get("/sales/" + ids.get(1)).ok().get("items").valueStream().filter(x -> x.get("name").asString().equals("Qumësht")).findFirst().orElseThrow().get("id").asString();
        m.owner.post("/sales/" + ids.get(1) + "/return", Map.of("id", id(), "reason", "x", "method", "credit", "restock", true, "items", List.of(Map.of("saleItemId", item, "qty", 1)))).ok();
        String month = LocalDate.now(ZONE).withDayOfMonth(1).toString();
        var w = m.owner.get("/invoices/waiting").ok();
        assertEquals(1, w.size());
        eq("42.35", w.get(0).get("total").decimalValue()); // 6 × 7,39 − 1,99
        assertTrue(m.owner.get("/reports/edi/check?month=" + month).ok().get("problems").get(0).get("bad").asBoolean());
        var before = cells(m.owner, "/reports/edi?book=sales&month=" + month);

        m.staff("ark", List.of("pos.sell", "pos.credit")).post("/invoices/monthly", Map.of("customerId", k, "month", month)).fails(403);
        var r = m.owner.post("/invoices/monthly", Map.of("customerId", k, "month", month)).ok();
        m.owner.post("/invoices/monthly", Map.of("customerId", k, "month", month)).fails(409);
        var d = m.owner.get("/invoices/" + r.get("id").asString()).ok().get("doc");
        eq("42.35", d.get("total").decimalValue());
        assertEquals(6, d.get("lines").size());
        assertTrue(d.get("lines").get(0).get("delivery").asString().startsWith("D-"));
        eq("30", d.get("rates").get(0).get("net").decimalValue()); // 30 copë me 8%
        eq("8.44", d.get("rates").get(1).get("net").decimalValue()); // 5 copë me 18%
        assertEquals(LocalDate.now(ZONE).plusDays(15).toString(), d.get("due").asString());

        // Libri: qarkullimi pa faturat, pastaj secila faturë. Shuma para dhe pas lëshimit është e njëjtë.
        var after = cells(m.owner, "/reports/edi?book=sales&month=" + month);
        eq("1.69", new BigDecimal(after.get("M4"))); // vetëm shitja e zakonshme
        assertEquals("1", after.get("E4"));
        var line = java.util.stream.IntStream.rangeClosed(4, 8).filter(i -> r.get("number").asString().equals(after.get("C" + i))).findFirst().orElseThrow();
        assertEquals("Kafe 811111111 331111111", after.get("D" + line) + " " + after.get("E" + line) + " " + after.get("F" + line));
        eq("8.44", new BigDecimal(after.get("M" + line)));
        eq("30.00", new BigDecimal(after.get("S" + line)));
        assertEquals(sums(before), sums(after));
        eq(m.owner.get("/reports/sales?from=" + month + "&to=" + today()).ok().get("totals").get("netRevenue").decimalValue().toPlainString(), sums(after));
        assertTrue(m.owner.get("/reports/edi/check?month=" + month).ok().get("problems").valueStream().noneMatch(x -> x.get("bad").asBoolean()));

        // Kthimi pas faturës: notë krediti me minus në të njëjtën kolonë.
        String again = m.owner.get("/sales/" + ids.get(0)).ok().get("items").valueStream().filter(x -> x.get("name").asString().equals("Qumësht 8")).findFirst().orElseThrow().get("id").asString();
        m.owner.post("/sales/" + ids.get(0) + "/return", Map.of("id", id(), "reason", "x", "method", "credit", "restock", true, "items", List.of(Map.of("saleItemId", again, "qty", 5)))).ok();
        var book = cells(m.owner, "/reports/edi?book=sales&month=" + month);
        eq("-5", sums(book).subtract(sums(after)));
        eq(m.owner.get("/reports/sales?from=" + month + "&to=" + today()).ok().get("totals").get("netRevenue").decimalValue().toPlainString(), sums(book));
        eq("36.95", m.owner.get("/customers/" + k).ok().get("balance").decimalValue());

        // Dhjetori lëshuar në janar: mbetet te libri i muajit të mallit.
        var past = docSale(m, "monthly", h, "credit", 1, "1.99", "1.99");
        m.owner.post("/sales", past).ok();
        LocalDate prev = LocalDate.parse(month).minusMonths(1);
        db.exec("update sales set sold_at = :t where id = :i", "t", prev.plusDays(9).atTime(12, 0).atZone(ZONE).toInstant(), "i", UUID.fromString(saleId(past)));
        var waits = m.owner.get("/dashboard").ok().get("invoices").get("waiting");
        assertEquals(LocalDate.parse(month).plusDays(13).toString(), waits.valueStream().filter(x -> x.get("name").asString().equals("Hotel")).findFirst().orElseThrow().get("until").asString());
        String no = m.owner.post("/invoices/monthly", Map.of("customerId", h, "month", prev.toString())).ok().get("number").asString();
        assertTrue(cells(m.owner, "/reports/edi?book=sales&month=" + prev).containsValue(no));
        assertFalse(cells(m.owner, "/reports/edi?book=sales&month=" + month).containsValue(no));
    }

    private static BigDecimal sums(Map<String, String> cells) {
        BigDecimal t = BigDecimal.ZERO;
        for (var e : cells.entrySet()) if (e.getKey().matches("[GMS]([4-9]|\\d{2,})")) t = t.add(new BigDecimal(e.getValue()));
        return t.stripTrailingZeros();
    }

    @Test
    void aProformaTouchesNothingUntilItBecomesAnInvoice() {
        Market m = invoicing();
        String k = buyer(m.owner, "Restorant", NUI);
        Client cashier = m.staff("ark", List.of("pos.sell"));
        var body = new HashMap<String, Object>(Map.of("id", id(), "storeId", m.store, "customerId", k, "items", List.of(Map.of("productId", m.product, "qty", 4, "unitPrice", "1.99"))));
        var p = cashier.post("/proformas", body).ok();
        assertEquals("P-" + LocalDate.now(ZONE).getYear() + "-00001", p.get("number").asString());
        eq("7.96", p.get("total").decimalValue());
        eq("10", m.stock());
        eq("0", m.owner.get("/customers/" + k).ok().get("balance").decimalValue());
        assertEquals("proforma", cashier.get("/proformas/" + p.get("id").asString()).ok().at("/doc/kind").asString());
        new Market().owner.get("/proformas/" + p.get("id").asString()).fails(404);
        // Punëtori pa të drejtë zbritjeje nuk e ofron më lirë.
        body.put("id", id());
        body.put("items", List.of(Map.of("productId", m.product, "qty", 4, "unitPrice", "1")));
        cashier.post("/proformas", body).fails(403);
        body.put("items", List.of(Map.of("productId", m.product, "qty", 4, "unitPrice", "1.99")));
        body.put("validUntil", "2020-01-01");
        cashier.post("/proformas", body).fails(400);

        var s = docSale(m, "invoice", k, "card", 4, "1.99", "7.96");
        s.put("proformaId", p.get("id").asString());
        assertEquals(1, cashier.get("/pos/buyers/" + k).ok().get("proformas").size());
        cashier.post("/sales", s).ok();
        var used = cashier.get("/pos/buyers/" + k).ok();
        assertEquals(0, used.get("proformas").size());
        eq("4", used.get("last").get("items").get(0).get("qty").decimalValue());
        var twice = docSale(m, "invoice", k, "card", 4, "1.99", "7.96");
        twice.put("proformaId", p.get("id").asString());
        cashier.post("/sales", twice).fails(409);
        cashier.post("/proformas/" + p.get("id").asString() + "/cancel", null).fails(409);

        // Pagesa para mallit: fatura atë ditë, malli pret, pjesa tjetër borxh.
        body.put("id", id());
        body.remove("validUntil");
        String two = m.owner.post("/proformas", body).ok().get("id").asString(), sale = id();
        m.owner.put("/products/" + m.product, Map.of("name", "Qumësht", "unit", "copë", "salePrice", "2.50", "costPrice", "1", "vatRate", 18)).ok(); // çmimi rritet ndërkohë
        cashier.post("/proformas/" + two + "/paid", Map.of("saleId", sale, "registerId", m.register, "amount", 5, "method", "bank")).fails(403);
        m.owner.post("/proformas/" + two + "/paid", Map.of("saleId", sale, "registerId", m.register, "amount", 9, "method", "bank")).fails(400);
        m.owner.post("/proformas/" + two + "/paid", Map.of("saleId", sale, "registerId", m.register, "amount", 5, "method", "till")).fails(400);
        m.owner.post("/proformas/" + two + "/paid", Map.of("saleId", sale, "registerId", m.register, "amount", 5, "method", "bank")).ok();
        m.owner.post("/proformas/" + two + "/paid", Map.of("saleId", id(), "registerId", m.register, "amount", 5, "method", "bank")).fails(409);
        var c = m.owner.get("/customers/" + k).ok();
        eq("2.96", c.get("balance").decimalValue());
        eq("2.96", c.get("invoices").get(0).get("open").decimalValue());
        assertTrue(c.get("deliveries").get(0).get("goodsWaiting").asBoolean());
        eq("2", m.stock());
        var goods = cashier.get("/pos/buyers/" + k).ok().get("goods");
        assertEquals(1, goods.size());
        eq("4", goods.get(0).get("items").get(0).get("qty").decimalValue());
        assertTrue(cashier.post("/sales/" + sale + "/taken", Map.of()).ok().get("deliveryNo").asString().startsWith("D-"));
        cashier.post("/sales/" + sale + "/taken", Map.of()).fails(409);
    }

    @Test
    void businessDebtsFollowTheInvoicesAndBigOnesAreNotPaidInCash() {
        Market m = invoicing();
        String dear = m.product("Kafe", "10", "6", "1000"), k = buyer(m.owner, "K", NUI);
        java.util.function.IntFunction<String> buy = q -> {
            var s = docSale(m, "invoice", k, "credit", 1, "10", q * 10 + "");
            s.put("items", List.of(Map.of("productId", dear, "qty", q, "unitPrice", 10)));
            return m.owner.post("/sales", s).ok().get("invoice").get("id").asString();
        };
        String a = buy.apply(5), b = buy.apply(40), c = buy.apply(10);
        java.util.function.Function<String, BigDecimal> open = i -> one(m.owner.get("/customers/" + k).ok().get("invoices"), i).get("open").decimalValue();
        var pay = new HashMap<String, Object>(Map.of("id", id(), "amount", 20, "method", "till", "registerId", m.register));
        m.owner.post("/customers/" + k + "/payments", pay).ok(); // pa faturë: më e vjetra
        eq("30", open.apply(a));
        pay.putAll(Map.of("id", id(), "amount", 100)); // do ta prekte faturën mbi 300 €
        assertTrue(m.owner.post("/customers/" + k + "/payments", pay).fails(409).body().toString().contains("300 €"));
        pay.putAll(Map.of("invoiceId", b, "amount", 50));
        m.owner.post("/customers/" + k + "/payments", pay).fails(409); // as me pjesë
        pay.put("method", "bank");
        m.owner.post("/customers/" + k + "/payments", pay).ok();
        eq("350", open.apply(b));
        pay.putAll(Map.of("id", id(), "invoiceId", c, "amount", 101));
        m.owner.post("/customers/" + k + "/payments", pay).fails(400); // më shumë se fatura
        pay.putAll(Map.of("amount", 100, "method", "till"));
        m.owner.post("/customers/" + k + "/payments", pay).ok();
        eq("0", open.apply(c));
        eq("30", open.apply(a));
        String stranger = buyer(m.owner, "T", "812222222");
        pay.putAll(Map.of("id", id(), "invoiceId", a, "amount", 1));
        m.owner.post("/customers/" + stranger + "/payments", pay).fails(404);
        // Shuma e hapur e faturave është gjithmonë borxhi.
        eq("380", m.owner.get("/customers/" + k).ok().get("balance").decimalValue());
        db.exec("update invoices set due_date = current_date - 6 where id = :i", "i", UUID.fromString(a));
        var row = one(m.owner.get("/customers").ok(), k);
        eq("380", row.get("open").decimalValue());
        eq("30", row.get("late").decimalValue());
        assertEquals(2, row.get("unpaid").asInt());
        eq("30", m.owner.get("/dashboard").ok().get("invoices").get("late").get(0).get("amount").decimalValue());
        // Pagesa pa internet mbi 300 € ka ndodhur: ruhet.
        m.owner.queued(id(), java.time.Instant.now().minusSeconds(300).toString(), "/customers/" + k + "/payments", Map.of("id", id(), "amount", 350, "method", "till", "registerId", m.register)).ok();
        eq("30", m.owner.get("/customers/" + k).ok().get("balance").decimalValue());
    }

    @Test
    void manyTillsGiveInvoiceNumbersWithoutGaps() throws Exception {
        Market m = invoicing();
        String k = buyer(m.owner, "K", NUI);
        try (var pool = Executors.newFixedThreadPool(8)) {
            var jobs = new ArrayList<java.util.concurrent.Future<?>>();
            for (int i = 0; i < 40; i++) {
                int n = i;
                jobs.add(pool.submit(() -> {
                    var s = docSale(m, n % 4 == 0 ? "monthly" : "invoice", k, n % 4 == 0 ? "credit" : "card", n % 5 == 4 ? 99999999 : 1, "1.99", "1.99"); // çdo i pesti refuzohet
                    m.owner.post("/sales", s);
                    // I njëjti biznes nga dy arka njëkohësisht krijohet një herë.
                    buyer(m.owner, "B" + n, "81333333" + n % 3);
                }));
            }
            for (var j : jobs) j.get();
        }
        UUID b = UUID.fromString(m.businessId);
        var seq = db.list("select seq from invoices where business_id = :b order by seq", "b", b).stream().map(x -> (int) x.lng("seq")).toList();
        assertTrue(seq.size() > 15, "" + seq.size());
        assertEquals(java.util.stream.IntStream.rangeClosed(1, seq.size()).boxed().toList(), seq);
        var d = db.list("select delivery_no from sales where business_id = :b and delivery_no is not null order by 1", "b", b);
        assertEquals("%05d".formatted(d.size()), d.getLast().str("deliveryNo").substring(7));
        assertEquals(3, db.one("select count(*) as n from customers where business_id = :b and tax_number like '81333333%'", "b", b).lng("n"));
        String month = LocalDate.now(ZONE).withDayOfMonth(1).toString();
        try (var pool = Executors.newFixedThreadPool(4)) { // fatura e muajit nga katër veta: një
            var ok = java.util.stream.IntStream.range(0, 4).mapToObj(i -> pool.submit(() -> m.owner.post("/invoices/monthly", Map.of("customerId", k, "month", month)).status())).toList();
            int good = 0;
            for (var f : ok) if (f.get() == 200) good++;
            assertEquals(1, good);
        }
    }

    @Test
    void theCopyKeepsTheInvoicesAndTheNextNumber() throws Exception {
        Market m = invoicing();
        String k = buyer(m.owner, "K", NUI);
        m.owner.post("/sales", docSale(m, "invoice", k, "credit", 2, "1.99", "3.98")).ok();
        var x = docSale(m, "invoice", k, "card", 1, "1.99", "1.99");
        m.owner.post("/sales", x).ok();
        m.owner.post("/sales/" + saleId(x) + "/void", Map.of("reason", "g")).ok();
        m.owner.post("/sales", docSale(m, "monthly", k, "credit", 1, "1.99", "1.99")).ok();
        m.owner.post("/proformas", Map.of("id", id(), "storeId", m.store, "customerId", k, "items", List.of(Map.of("productId", m.product, "qty", 1, "unitPrice", "1.99")))).ok();
        String inv = db.one("select id from invoices where business_id = :b and seq = 1", "b", UUID.fromString(m.businessId)).id("id").toString();
        m.owner.post("/customers/" + k + "/payments", Map.of("id", id(), "amount", 1, "method", "bank", "invoiceId", inv)).ok();
        byte[] copy = raw("GET", "/settings/copy", m.owner, null).body();
        UUID b = UUID.fromString(m.businessId);
        String before = print(b);
        for (String t : com.marketetos.copy.CopyTables.reversed()) db.exec("delete from " + t + " where business_id = :b", "b", b);
        db.exec("delete from businesses where id = :b", "b", b);
        assertEquals(200, raw("POST", "/admin/restore", admin(), copy).statusCode());
        assertEquals(before, print(b));
        admin().post("/admin/businesses/" + b + "/reset-owner", Map.of("password", "fjalekalim1")).ok();
        Client again = new Client().loginAndChange("own" + m.tag, "fjalekalim1");
        assertTrue(again.post("/sales", docSale(m, "invoice", k, "card", 1, "1.99", "1.99")).ok().get("invoice").get("number").asString().endsWith("-00004"));
        eq("2.98", one(again.get("/customers/" + k).ok().get("invoices"), inv).get("open").decimalValue());
    }

    @Test
    void theStockListShowsTheChosenDay() throws Exception {
        Market m = invoicing();
        String b = m.product("Kafe", "5", "2.36", "20"), s = supplier(m, "D", "taxNumber", "810000001", "vatNumber", "330000001");
        m.owner.post("/sales", m.sale("3", "1.99", "cash", "5.97")).ok();
        // Krejt deri tani ndodhi para 10 ditësh; pas saj shitje, pranim me çmim tjetër dhe hedhje.
        db.exec("update stock_movements set created_at = created_at - interval '10 days' where business_id = :b", "b", UUID.fromString(m.businessId));
        m.owner.post("/sales", m.sale("2", "1.99", "cash", "3.98")).ok();
        m.owner.post("/supply/purchases", bill(m, s, m.product, 100, "3", "invoiceNumber", "F1")).ok();
        m.owner.post("/supply/purchases", bill(m, s, b, 200, "2.95", "invoiceNumber", "F2")).ok();
        String then = LocalDate.now(ZONE).minusDays(5).toString();
        var c = cells(m.owner, "/reports/stock-list?date=" + then, 2);
        assertTrue(c.containsValue("Qumësht") && c.containsValue("Kafe"));
        var values = c.values();
        assertTrue(values.contains("7.000") && values.contains("20.000"), "" + c);
        assertTrue(values.contains("7.00") && values.contains("5.93"), "" + c); // 7 × 1,00 me kosto të asaj dite, pa TVSH 5,93
        assertTrue(values.contains("47.20") && values.contains("40.00"));
        assertTrue(values.contains("45.93")); // gjithsej pa TVSH
        var now = cells(m.owner, "/reports/stock-list?date=" + today(), 2);
        assertTrue(now.containsValue("105.000") && now.containsValue("220.000"));
        m.owner.get("/reports/stock-list?date=2999-01-01").fails(400);
        m.staff("rap", List.of("reports.view")).get("/reports/stock-list?date=" + then).fails(403);
        var big = cells(m.owner, "/reports/big-purchases?year=" + LocalDate.now(ZONE).getYear());
        assertTrue(big.containsValue("D") && big.containsValue("890.00") && big.containsValue("810000001"));
        m.owner.get("/reports/big-purchases?year=1").fails(400);
    }

    @Test
    void importedBusinessesKeepTheirTaxData() {
        Market m = invoicing();
        buyer(m.owner, "Kafe Bora", NUI);
        var r = m.owner.post("/people-import", Map.of("kind", "customers", "storeId", m.store, "rows", List.of(
                Map.of("name", "Restorant", "taxNumber", "812222222", "vatNumber", "331111112", "address", "Rr. X", "debt", 10), Map.of("name", "Kafe Bora SH.P.K.", "taxNumber", NUI), Map.of("name", "Agimi")))).ok();
        assertEquals("2 1", r.get("created").asInt() + " " + r.get("skipped").asInt());
        var c = m.owner.get("/customers").ok().valueStream().filter(x -> x.get("name").asString().equals("Restorant")).findFirst().orElseThrow();
        assertTrue(c.get("company").asBoolean());
        assertEquals("Rr. X", c.get("address").asString());
        m.owner.post("/people-import", Map.of("kind", "customers", "storeId", m.store, "rows", List.of(Map.of("name", "Z", "taxNumber", "5")))).fails(400);
    }

    @Test
    void theInvoiceGoesByMailOnlyToTheBusiness() throws Exception {
        try (Post p = post()) {
            admin().put("/admin/mail", mailBody(p, "sekret")).ok();
            Market m = invoicing();
            String k = buyer(m.owner, "K", NUI);
            var s = docSale(m, "invoice", k, "card", 1, "1.99", "1.99");
            String i = m.owner.post("/sales", s).ok().get("invoice").get("id").asString();
            byte[] pdf = ("%PDF-1.4\n" + "x".repeat(500)).getBytes();
            assertEquals(409, sendFile(m.owner, "/invoices/" + i + "/email", pdf)); // pa adresë
            m.owner.put("/customers/" + k, Map.of("name", "K", "email", "kafe@bora.test")).ok();
            assertEquals(400, sendFile(m.owner, "/invoices/" + i + "/email", "MZ jo pdf".repeat(50).getBytes()));
            assertEquals(403, sendFile(m.staff("ark", List.of("pos.sell")), "/invoices/" + i + "/email", pdf));
            assertEquals(404, sendFile(new Market().owner, "/invoices/" + i + "/email", pdf));
            assertEquals(200, sendFile(m.owner, "/invoices/" + i + "/email", pdf));
        }
    }

    private int sendFile(Client c, String path, byte[] file) throws Exception {
        var out = new java.io.ByteArrayOutputStream();
        out.write("--kufi\r\nContent-Disposition: form-data; name=\"file\"; filename=\"f.pdf\"\r\nContent-Type: application/pdf\r\n\r\n".getBytes());
        out.write(file);
        out.write("\r\n--kufi--\r\n".getBytes());
        return http.send(HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Authorization", "Bearer " + c.token).header("Content-Type", "multipart/form-data; boundary=kufi").POST(HttpRequest.BodyPublishers.ofByteArray(out.toByteArray())).build(), HttpResponse.BodyHandlers.ofString()).statusCode();
    }

    @Test
    void withTheLiveCouponAnInvoiceNeedsNoCoupon() throws Exception {
        try (var f = new Fiscal("live")) {
            Market m = f.m;
            m.owner.put("/settings/business", Map.of("name", "Demo", "taxNumber", "810000000", "address", "Rr. A 1", "vatRegistered", true, "defaultVat", 18, "receiptFooter", "", "expiryAlertDays", 14)).ok();
            m.owner.put("/settings/invoice", Map.of("legalName", "Demo", "vatNumber", "330000000")).ok();
            String k = buyer(m.owner, "K", NUI);
            m.owner.post("/sales", m.sale("1", "1.99", "cash", "1.99")).fails(409); // pa kupon jo
            var s = docSale(m, "invoice", k, "cash", 1, "1.99", "1.99");
            m.owner.post("/sales", s).ok();
            assertFalse(m.owner.get("/sales/" + saleId(s)).ok().get("couponDue").asBoolean());
            assertEquals(0, m.owner.get("/sales?status=uncouponed").ok().get("rows").size());
            var c = f.sale("live");
            m.owner.post("/sales", c).ok();
            f.send(c); // asnjë kupon nuk mbetet në pritje për provat e tjera
            assertTrue(m.owner.post("/invoices/sales/" + c.get("id"), Map.of("customerId", k)).fails(409).body().toString().contains("kupon"));
            c = f.sale("live");
            c.put("doc", "invoice");
            c.put("customerId", k);
            m.owner.post("/sales", c).fails(400); // ose kupon, ose faturë
        }
    }

    /** ATK-ja e thotë gabimin në forma të ndryshme: pronari e lexon gjithmonë arsyen, kurrë «Ndodhi një gabim». */
    @Test
    void theRegistrationSaysWhatTheTaxOfficeSaid() throws Exception {
        try (var f = new Fiscal("test")) {
            String path = "/fiscal/registers/" + f.m.register + "/verify";
            for (String[] x : new String[][]{{"400", "{\"error\":\"Nuk ekziston\"}", "Nuk ekziston"}, {"400", "{\"error\":{\"code\":7,\"message\":\"POS i panjohur\"}}", "POS i panjohur"}, {"422", "{\"error\":[\"NUI i gabuar\"]}", "NUI i gabuar"},
                    {"422", "{\"errors\":{\"pos_id\":[\"i zënë\"]}}", "i zënë"}, {"404", "{\"message\":\"Biznesi mungon\"}", "Biznesi mungon"}, {"400", "{\"detail\":\"kod i gabuar\"}", "kod i gabuar"}, {"500", "<html>gabim</html>", "500"}, {"404", "", "404"}, {"400", "[]", "400"}, {"400", "\"tekst\"", "tekst"},
                    {"200", "{\"business_name\":{\"a\":1}}", "papritur"}, {"200", "{}", "papritur"}, {"200", "null", "200"}, {"302", "", "302"}}) {
                f.caStatus = Integer.parseInt(x[0]);
                f.ca = x[1];
                String said = f.m.owner.post(path, Map.of("pos", 1)).fails(409).body().get("message").asString();
                assertTrue(said.contains(x[2]), x[1] + " → " + said);
            }
            // Edhe kuponi: arsyeja si objekt nuk e lë dërgimin pezull.
            f.ca = null;
            f.status = 400;
            f.answer = "{\"error\":{\"code\":3,\"message\":\"Nënshkrimi i gabuar\"}}";
            var sale = f.sale("test");
            f.m.owner.post("/sales", sale).ok();
            var r = f.send(sale);
            assertEquals("failed", r.get("status").asString());
            assertTrue(r.get("error").asString().contains("Nënshkrimi i gabuar"), "" + r);
        }
    }

    /** Ushtrim: kuponi bëhet pa asnjë numër nga ATK-ja, nuk i dërgohet askujt, dhe pas ushtrimit shitja nuk mbetet e bllokuar. */
    @Test
    void practiceNeverReachesTheTaxOffice() throws Exception {
        try (var f = new Fiscal("test")) {
            var plain = new Market(); // pa NUI, pa numër njësie, pa kod
            plain.owner.put("/fiscal/settings", Map.of("mode", "train", "stores", List.of())).ok();
            plain.owner.put("/fiscal/registers/" + plain.register, Map.of("pos", 1, "serials", true, "mode", "train", "publicKey", f.pem)).ok();
            assertEquals("train", plain.owner.get("/fiscal/registers").ok().get(0).get("fiscalMode").asString());
            plain.owner.post("/fiscal/registers/" + plain.register + "/verify", Map.of("pos", 1)).fails(400);

            var tested = f.sale("test"); // para ushtrimit
            f.m.owner.post("/sales", tested).ok();
            assertEquals("sent", f.send(tested).get("status").asString());
            f.m.owner.put("/fiscal/settings", f.settings("train", 5130484)).ok();
            f.register("train");
            f.got.clear();
            var sale = f.sale("train");
            f.m.owner.post("/sales", sale).ok();
            assertEquals("sent", f.send(sale).get("status").asString());
            String id = "" + ((Map<?, ?>) sale.get("fiscal")).get("id");
            f.m.owner.post("/fiscal/coupons/" + id + "/retry", Map.of()).ok();
            f.sender.send();
            assertEquals(List.of(), f.got);
            String list = "/fiscal/coupons?from=" + today() + "&to=" + today();
            var totals = f.m.owner.get(list).ok().get("totals");
            assertEquals(1, totals.get("train").asInt());
            assertEquals(1, totals.get("sent").asInt());
            assertEquals(0, totals.get("pending").asInt());

            // Kthimi gjatë ushtrimit do kuponin e vet; ai i provës së kaluar nuk e bllokon.
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "ushtrim")).fails(409);
            var back = f.next("1.99", "train");
            back.put("reference", ((Map<?, ?>) sale.get("fiscal")).get("no"));
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "ushtrim", "fiscal", back)).ok();
            f.m.owner.post("/sales/" + tested.get("id") + "/void", Map.of("reason", "provë")).ok();

            // Mbaroi ushtrimi: shitja e tij anulohet pa kupon, dhe mund të marrë kupon tjetër.
            var one = f.sale("train");
            var two = f.sale("train");
            f.m.owner.post("/sales", one).ok();
            f.m.owner.post("/sales", two).ok();
            f.m.owner.put("/fiscal/settings", f.settings("off", 5130484)).ok();
            f.m.owner.post("/sales/" + one.get("id") + "/void", Map.of("reason", "ushtrim")).ok();
            f.m.owner.put("/fiscal/settings", f.settings("test", 5130484)).ok();
            f.register("test");
            assertTrue(f.m.owner.get("/sales/" + two.get("id")).ok().get("couponDue").asBoolean());
            var real = f.next("1.99", "test");
            f.m.owner.post("/fiscal/sales/" + two.get("id") + "/coupon", real).ok();
            assertEquals("sent", f.send(Map.of("fiscal", real)).get("status").asString());
            assertEquals(1, f.got.size());
            assertFalse(f.m.owner.get("/sales/" + two.get("id")).ok().get("couponDue").asBoolean());
        }
    }

    /** Kuponi i vërtetë nuk anulohet me një kupon ushtrimi. */
    @Test
    void practiceDoesNotCancelARealCoupon() throws Exception {
        try (var f = new Fiscal("live")) {
            var sale = f.sale("live");
            f.m.owner.post("/sales", sale).ok();
            assertEquals("sent", f.send(sale).get("status").asString());
            f.m.owner.put("/fiscal/settings", f.settings("train", 5130484)).ok();
            f.register("train");
            var back = f.next("1.99", "train");
            back.put("reference", ((Map<?, ?>) sale.get("fiscal")).get("no"));
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "x", "fiscal", back)).fails(409);
            f.m.owner.post("/sales/" + sale.get("id") + "/void", Map.of("reason", "x")).fails(409);
        }
    }

    /** U fshi derisa një arkë punonte pa internet: puna e saj pranohet, dhe borxhi nuk mbetet te dikush që nuk shihet. */
    @Test
    void workDoneOfflineBringsTheDeletedPersonBack() {
        var m = new Market();
        String c = m.owner.post("/customers", Map.of("name", "Fshihet", "company", true, "taxNumber", "811234567", "address", "Rr. A")).ok().get("id").asString();
        String s = m.owner.post("/supply/suppliers", Map.of("name", "Fshihet")).ok().get("id").asString();
        m.owner.call("DELETE", "/customers/" + c, null).ok();
        m.owner.call("DELETE", "/supply/suppliers/" + s, null).ok();
        m.owner.post("/customers", Map.of("name", "I ri", "company", true, "taxNumber", "811234567", "address", "Rr. B")).ok();
        var sale = m.sale("1", "1.99", "credit", "1.99");
        sale.put("customerId", c);
        m.owner.post("/sales", sale).fails(400);
        sale.putAll(Map.of("offline", true, "soldAt", java.time.Instant.now().toString()));
        m.owner.post("/sales", sale).ok();
        var found = new ArrayList<String>();
        for (var x : m.owner.get("/customers").ok()) if (x.get("id").asString().equals(c)) found.add(x.get("balance").asString());
        assertEquals(List.of("1.99"), found);
        m.owner.call("DELETE", "/customers/" + c, null).fails(409);

        var goods = Map.of("id", UUID.randomUUID().toString(), "storeId", m.store, "supplierId", s, "items", List.of(Map.of("productId", m.product, "qty", 2, "unitCost", 1)));
        m.owner.post("/supply/purchases", goods).fails(409);
        m.owner.queued(UUID.randomUUID().toString(), java.time.Instant.now().minusSeconds(60).toString(), "/supply/purchases", goods).ok();
        assertTrue(m.owner.get("/supply/suppliers").ok().toString().contains(s));
    }
}
