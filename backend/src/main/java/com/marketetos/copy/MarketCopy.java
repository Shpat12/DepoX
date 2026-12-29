package com.marketetos.copy;

import com.marketetos.core.*;
import org.springframework.stereotype.Service;
import tools.jackson.databind.ObjectMapper;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.zip.*;

/**
 * Kopja e plotë e një marketi: një rresht JSON për çdo rresht të databazës, i ngjeshur. Aplikacioni e enkripton para se ta ruajë.
 * Jashtë mbeten fjalëkalimet, sesionet, çelësat e pajisjeve dhe fotot e faturave.
 */
@Service
public class MarketCopy {
    /** Sipas varësive: çdo tabelë vjen pas atyre që u referohet. */
    static final List<String> TABLES = List.of("stores", "registers", "users", "roles", "user_roles", "user_stores", "categories", "products", "product_barcodes", "stock", "suppliers", "supplier_products", "supplier_names",
            "customers", "shifts", "cash_movements", "sales", "sale_items", "sale_payments", "returns", "return_items", "doc_counters", "invoices", "invoice_sales", "proformas", "customer_ledger", "fiscal_coupons", "fiscal_log", "purchase_orders", "purchase_order_items",
            "purchases", "purchase_items", "supplier_payments", "supplier_returns", "supplier_return_items", "recurring_expenses", "recurring_skips", "expenses", "work_hours", "staff_pay", "stock_movements", "audit_log");
    static final Set<String> LEFT_OUT = Set.of("sessions", "idempotency", "devices", "purchase_files", "subscription_payments", "imports", "import_rows", "lan_keys", "audit_heads", "people_imports", "count_lists");
    private static final String SECRETS = " - array['password_hash','totp_secret','totp_pending','totp_codes','totp_step','failed_logins','locked_until','temp_until']";
    private static final int FORMAT = 1, BATCH = 500;

    private final Db db;
    private final ObjectMapper json;
    private final LogKey key;

    public MarketCopy(Db db, ObjectMapper json, LogKey key) {
        this.key = key;
        this.db = db;
        this.json = json;
    }

    /** Brenda transaksionit të marketit: databaza vetë i jep vetëm rreshtat e tij. */
    public void write(OutputStream to) throws IOException {
        // Një pamje e vetme e databazës, që shitja e bërë gjatë kopjimit të mos hyjë përgjysmë.
        try (var w = new BufferedWriter(new OutputStreamWriter(new GZIPOutputStream(to), StandardCharsets.UTF_8))) {
            w.write("{\"marketetos\":" + FORMAT + ",\"business\":" + db.one("select to_jsonb(b)::text as j from businesses b").str("j") + "}\n");
            for (String t : TABLES) {
                boolean ordered = db.find("select 1 as x from pg_attribute where attrelid = :t::regclass and attname = 'id' and attidentity <> ''", "t", t).isPresent();
                db.each("select (to_jsonb(x)" + (t.equals("users") ? SECRETS : t.equals("audit_log") ? " - array['seal','seal_no']" : "") + ")::text from " + t + " x" + (ordered ? " order by id" : ""), row -> {
                    try {
                        w.write(t);
                        w.write('\t');
                        // Kopja hapet në çdo server: historia shkruhet me tekst, sepse çelësi i këtij serveri nuk del me të.
                        w.write(t.equals("audit_log") ? opened(row) : row);
                        w.write('\n');
                    } catch (IOException e) {
                        throw new UncheckedIOException(e);
                    }
                });
            }
            w.write("fund\n");
        }
    }

    private String opened(String row) {
        var r = (tools.jackson.databind.node.ObjectNode) json.readTree(row);
        return r.put("summary", key.open(r.get("summary").asString())).toString();
    }

    /** Rikthen marketin në një server ku ai nuk ekziston. Ose hyn i gjithi, ose asgjë. */
    public Map<String, Object> read(InputStream from) throws IOException {
        try (var r = new BufferedReader(new InputStreamReader(new Limited(new GZIPInputStream(from)), StandardCharsets.UTF_8))) {
            var head = json.readTree(Objects.requireNonNullElse(r.readLine(), "{}"));
            if (!head.has("business") || head.path("marketetos").asInt() != FORMAT) throw ApiException.bad("Skedari nuk është kopje e një marketi.");
            String name = head.get("business").get("name").asString();
            UUID id = UUID.fromString(head.get("business").get("id").asString());
            if (db.find("select id from businesses where id = :id", "id", id).isPresent()) throw ApiException.conflict("Marketi «" + name + "» ekziston në këtë server. Kopja rikthehet vetëm ku ai mungon.");
            insert("businesses", id, List.of(head.get("business").toString()));

            String line, table = "";
            var rows = new ArrayList<String>();
            long total = 0;
            while ((line = r.readLine()) != null && !line.equals("fund")) {
                int tab = line.indexOf('\t');
                String t = tab < 0 ? "" : line.substring(0, tab);
                if (!TABLES.contains(t)) throw ApiException.bad("Kopja është e dëmtuar.");
                if (!t.equals(table) || rows.size() == BATCH) {
                    insert(table, id, rows);
                    rows.clear();
                    table = t;
                }
                rows.add(line.substring(tab + 1));
                total++;
            }
            if (line == null) throw ApiException.bad("Kopja është e paplotë.");
            insert(table, id, rows);
            return Map.of("id", id, "name", name, "rows", total);
        } catch (ZipException | EOFException | tools.jackson.core.JacksonException e) {
            throw ApiException.bad("Kopja është e dëmtuar.");
        }
    }

    private void insert(String table, UUID business, List<String> rows) {
        if (rows.isEmpty()) return;
        String cols = db.one("""
                select string_agg(quote_ident(attname), ', ' order by attnum) as c from pg_attribute
                where attrelid = :t::regclass and attnum > 0 and not attisdropped and attgenerated = '' and attidentity = '' and (:b or attname <> 'business_id')""", "t", table, "b", table.equals("businesses")).str("c");
        boolean own = table.equals("businesses");
        // Punëtorët rikthehen pa fjalëkalim: Super Admin-i ia vendos pronarit, dhe ai punëtorëve të vet.
        // Vlerat që mungojnë në një kopje më të vjetër marrin vlerën e zakonshme të kolonës.
        String defaults = table.equals("users") ? "'{\"password_hash\":\"!\",\"must_change_password\":true,\"totp_codes\":[]}'::jsonb" : "'{}'::jsonb";
        db.exec("insert into " + table + " (" + cols + (own ? "" : ", business_id") + ") select " + cols + (own ? "" : ", :b::uuid")
                + " from (select " + standard(table) + " || " + defaults + " as d) base, jsonb_array_elements(:j::jsonb) with ordinality e(v, n), jsonb_populate_record(null::" + table + ", base.d || e.v) order by n",
                "b", business, "j", "[" + String.join(",", rows) + "]");
    }

    /** Vlerat e zakonshme të kolonave të thjeshta (tekst, numër, po/jo), për kopjet e një versioni më të vjetër. */
    private String standard(String table) {
        return "(select coalesce(jsonb_object_agg(a.attname, btrim(split_part(pg_get_expr(d.adbin, d.adrelid), '::', 1), chr(39))), '{}') from pg_attribute a join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum"
                + " where a.attrelid = '" + table + "'::regclass and a.attgenerated = '' and a.attidentity = '' and pg_get_expr(d.adbin, d.adrelid) !~ '[()]')";
    }

    /** Një skedar i vogël që hapet në terabajtë nuk e mbush serverin. */
    private static class Limited extends FilterInputStream {
        private long left = 4L << 30;
        Limited(InputStream in) { super(in); }
        @Override public int read() throws IOException { int b = super.read(); if (b >= 0 && --left < 0) throw ApiException.bad("Kopja është shumë e madhe."); return b; }
        @Override public int read(byte[] b, int o, int l) throws IOException { int n = super.read(b, o, l); if (n > 0 && (left -= n) < 0) throw ApiException.bad("Kopja është shumë e madhe."); return n; }
    }
}
