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
        Res call(String method, String path, Object body) {
            try {
                var b = HttpRequest.newBuilder(URI.create("http://localhost:" + port + "/api" + path)).header("Content-Type", "application/json")
                        .method(method, body == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)));
                if (token != null) b.header("Authorization", "Bearer " + token);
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

    private Client admin() { return new Client().login("admin", "admin-test-1"); }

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
}
