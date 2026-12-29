package com.marketetos.finance;

import com.marketetos.core.*;
import org.springframework.stereotype.Component;

import java.io.*;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.regex.*;
import java.util.zip.*;

/**
 * Libri i Shitjes dhe Libri i Blerjes për EDI. Mbushet vetë mostra e ATK-së (resources/edi), që koka, kolonat dhe formulat të mbeten saktësisht të saja.
 * Numrat e kolonave janë kutitë e deklaratës së TVSH-së; shumat shkruhen pa TVSH, sepse mostra e llogarit vetë.
 */
@Component
class Edi {
    private static final DateTimeFormatter DAY = DateTimeFormatter.ofPattern("dd.MM.yyyy");
    private final Db db;

    Edi(Db db) { this.db = db; }

    /** Një rresht: data, numri i faturës, emri, NUI ose kodi, numri i TVSH-së, dhe shumat sipas shkronjës së kolonës. */
    record Line(LocalDate day, String invoice, String name, String nui, String vat, Map<Character, BigDecimal> sums) {}

    private record Book(String file, int columns, Map<Integer, String> formulas) {}
    private static final Book SALES = new Book("libri-i-shitjes", 24, Map.of(11, "H%1$d+I%1$d+J%1$d", 18, "(M%1$d+N%1$d+O%1$d+P%1$d+Q%1$d)*18%%", 23, "(S%1$d+T%1$d+U%1$d+V%1$d)*8%%", 24, "R%1$d+W%1$d")),
            PURCHASES = new Book("libri-i-blerjes", 29, Map.of(19, "(K%1$d+L%1$d+M%1$d+N%1$d+O%1$d+P%1$d+Q%1$d+R%1$d)*18%%", 28, "(T%1$d+U%1$d+V%1$d+W%1$d+X%1$d+Y%1$d+Z%1$d+AA%1$d)*8%%", 29, "S%1$d+AB%1$d"));

    private static char column(BigDecimal rate, char zero, char eight, char eighteen) {
        return switch (rate.stripTrailingZeros().toPlainString()) { case "0" -> zero; case "8" -> eight; case "18" -> eighteen; default -> throw ApiException.conflict("Norma " + Money.qty(rate) + "% nuk ekziston te libri i ATK-së. Ndryshojeni te produktet: 0, 8 ose 18."); };
    }

    static boolean nui(String s) { return TaxNumber.nui(s); }
    static boolean vat(String s) { return TaxNumber.vat(s); }

    /** Shitjet: një rresht për çdo ditë dhe pikë (qarkullimi ditor, kodi 1), pa kthimet dhe pa faturat, që kanë rreshtat e vet. Malli i kthyer te distributori është notë kreditore e pranuar. */
    List<Line> sales(Range r, String lines, Object[] p) {
        var out = new ArrayList<Line>();
        boolean many = db.one("select count(*) as n from stores where id = any(:s)", "s", Ctx.stores(null)).lng("n") > 1;
        var days = new LinkedHashMap<String, Line>();
        for (var v : db.list(lines + "select (l.at at time zone :tz)::date as day, st.id, st.name as store, l.vat_rate, sum(l.net) as net from lines l join stores st on st.id = l.store_id where l.doc is null group by 1, 2, 3, 4 order by 1, 3, 4", p)) {
            LocalDate day = (LocalDate) v.get("day");
            String where = many ? ", " + v.str("store") : "";
            days.computeIfAbsent(day + "/" + v.id("id"), k -> new Line(day, "Qarkullimi " + DAY.format(day) + where, "Qarkullimi ditor" + where, "1", null, new TreeMap<>()))
                    .sums().merge(column(v.num("vatRate"), 'G', 'S', 'M'), v.num("net"), BigDecimal::add);
        }
        // Faturat tatimore: secila në rreshtin e vet, te muaji kur u dha malli; nota e kreditit me minus në të njëjtat kolona.
        for (var i : db.list("select number, kind, supplied_on, month, doc -> 'buyer' ->> 'name' as name, doc -> 'buyer' ->> 'taxNumber' as nui, doc -> 'buyer' ->> 'vatNumber' as vat, doc ->> 'supplied' as last, x.rate, x.net from invoices,"
                + " jsonb_to_recordset(doc -> 'rates') as x(rate numeric, net numeric) where store_id = any(:stores) and supplied_on between :from and :to order by year, seq", p)) {
            var key = i.str("number");
            LocalDate day = i.get("month") == null ? (LocalDate) i.get("suppliedOn") : LocalDate.parse(i.str("last"));
            days.computeIfAbsent(key, k -> new Line(day, key, i.str("name"), i.str("nui"), i.str("vat"), new TreeMap<>())).sums().merge(column(i.num("rate"), 'G', 'S', 'M'), i.num("net"), BigDecimal::add);
        }
        // Shitjet që ende presin faturën nuk mungojnë nga libri; «problemet» e thonë me emër.
        for (var i : db.list("""
                select x.id, coalesce(x.delivery_no, 'Shitja #' || x.number) as no, (x.sold_at at time zone :tz)::date as day, c.name, c.tax_number, c.vat_number, l.vat_rate, sum(l.total - l.vat - coalesce(r.net, 0)) as net from sales x
                join sale_items l on l.sale_id = x.id join customers c on c.id = x.customer_id left join lateral (select sum(total - vat) as net from return_items where sale_item_id = l.id) r on true
                where x.doc is not null and x.status = 'completed' and x.store_id = any(:stores) and not exists (select from invoice_sales v where v.sale_id = x.id) and """ + Range.on("x.sold_at") + " group by x.id, c.id, l.vat_rate order by x.sold_at, x.number", p))
            days.computeIfAbsent("" + i.id("id"), k -> new Line((LocalDate) i.get("day"), i.str("no"), i.str("name"), i.str("taxNumber"), i.str("vatNumber"), new TreeMap<>())).sums().merge(column(i.num("vatRate"), 'G', 'S', 'M'), i.num("net"), BigDecimal::add);
        out.addAll(days.values());
        var notes = new LinkedHashMap<UUID, Line>();
        for (var v : db.list("select x.id, x.number, (x.created_at at time zone :tz)::date as day, s.name, s.tax_number, s.vat_number, i.vat_rate, i.total from supplier_returns x join supplier_return_items i on i.return_id = x.id join suppliers s on s.id = x.supplier_id"
                + " where x.store_id = any(:stores) and " + Range.on("x.created_at") + " order by x.created_at, x.id", p)) {
            if (!vat(v.str("vatNumber")) || v.num("vatRate").signum() == 0) continue; // pa TVSH nuk ka çka të korrigjohet
            notes.computeIfAbsent(v.id("id"), k -> new Line((LocalDate) v.get("day"), "Kthimi #" + v.get("number"), v.str("name"), v.str("taxNumber"), v.str("vatNumber"), new TreeMap<>()))
                    .sums().merge(column(v.num("vatRate"), 'G', 'T', 'N'), v.num("total").subtract(Money.vatOf(v.num("total"), v.num("vatRate"))), BigDecimal::add);
        }
        out.addAll(notes.values());
        out.sort(Comparator.comparing(Line::day));
        return out;
    }

    /** Blerjet: një rresht për çdo faturë. Distributori pa numër TVSH-je nuk e jep të drejtën e zbritjes, prandaj blerja shkon te [31]. */
    List<Line> purchases(Range r, Object[] p) {
        var bills = new LinkedHashMap<UUID, Line>();
        for (var v : db.list("""
                select u.id, u.invoice_date, u.invoice_number, u.number, s.name, s.tax_number, s.vat_number, x.vat_rate, sum(round(i.qty * i.unit_cost, 2)) as total from purchases u join suppliers s on s.id = u.supplier_id
                join purchase_items i on i.purchase_id = u.id join products x on x.id = i.product_id
                where not u.opening and u.store_id = any(:stores) and u.invoice_date between :from and :to group by u.id, s.id, x.vat_rate order by u.invoice_date, u.number, x.vat_rate""", p)) {
            boolean vat = vat(v.str("vatNumber")) && v.num("vatRate").signum() > 0;
            bills.computeIfAbsent(v.id("id"), k -> new Line((LocalDate) v.get("invoiceDate"), v.str("invoiceNumber") == null || v.str("invoiceNumber").isBlank() ? "#" + v.get("number") : v.str("invoiceNumber").trim(), v.str("name"), v.str("taxNumber"), v.str("vatNumber"), new TreeMap<>()))
                    .sums().merge(vat ? column(v.num("vatRate"), 'G', 'V', 'M') : 'G', vat ? v.num("total").subtract(Money.vatOf(v.num("total"), v.num("vatRate"))) : v.num("total"), BigDecimal::add);
        }
        return List.copyOf(bills.values());
    }

    /** Çka do ta ndalonte librin te EDI, ose do ta bënte të gabuar. */
    List<Map<String, Object>> problems(Range r, Object[] p) {
        var out = new ArrayList<Map<String, Object>>();
        var b = db.one("select vat_registered, vat_number, tax_number from businesses");
        for (var s : db.list("""
                select s.id, s.name, s.tax_number, s.vat_number, sum(u.total) as total, count(*) filter (where coalesce(trim(u.invoice_number), '') = '') as unnumbered from purchases u join suppliers s on s.id = u.supplier_id
                where not u.opening and u.store_id = any(:stores) and u.invoice_date between :from and :to group by s.id order by s.name""", p)) {
            if (!nui(s.str("taxNumber"))) out.add(Map.of("supplierId", s.id("id"), "bad", true, "text", s.str("name") + ": " + (s.str("taxNumber") == null || s.str("taxNumber").isBlank() ? "mungon numri fiskal" : "numri fiskal nuk është i rregullt")));
            if (!vat(s.str("vatNumber"))) out.add(Map.of("supplierId", s.id("id"), "bad", false, "text", s.str("name") + ": pa numër TVSH-je. Blerjet (" + Money.fmt(s.num("total")) + ") dalin pa të drejtë zbritjeje"));
            if (s.lng("unnumbered") > 0) out.add(Map.of("supplierId", s.id("id"), "bad", false, "text", s.str("name") + ": " + s.get("unnumbered") + " pranime pa numër fature. Del numri ynë"));
        }
        for (var w : db.list("select c.name, count(*) as n, sum(s.total) as total from sales s join customers c on c.id = s.customer_id where s.doc is not null and s.status = 'completed' and s.store_id = any(:stores) and " + Range.on("s.sold_at")
                + " and not exists (select from invoice_sales v where v.sale_id = s.id) and s.total > coalesce((select sum(total) from returns r where r.sale_id = s.id), 0) group by c.id order by c.name", p))
            out.addFirst(Map.of("bad", true, "invoice", true, "text", w.str("name") + ": " + w.get("n") + " blerje (" + Money.fmt(w.num("total")) + ") presin faturën. Lëshojeni te «Klientët», pastaj nxirreni librin"));
        if (!nui(b.str("taxNumber"))) out.addFirst(Map.of("bad", false, "text", "Numri fiskal i biznesit mungon te Cilësimet"));
        return out;
    }

    byte[] book(boolean sales, List<Line> lines, LocalDate end) {
        Book b = sales ? SALES : PURCHASES;
        // Libri deklarohet edhe pa transaksione: me zero.
        if (lines.isEmpty()) lines = List.of(new Line(end, "0", "Pa transaksione", "0", null, Map.of(sales ? 'M' : 'M', new BigDecimal("0"))));
        var out = new ByteArrayOutputStream();
        try (var in = new ZipInputStream(Objects.requireNonNull(Edi.class.getResourceAsStream("/edi/" + b.file() + ".xlsx"))); var zip = new ZipOutputStream(out)) {
            for (ZipEntry e; (e = in.getNextEntry()) != null; ) {
                byte[] data = in.readAllBytes();
                // Renditja e llogaritjes i takon rreshtave të mostrës; Excel e ndërton vetë përsëri.
                if (e.getName().equals("xl/calcChain.xml")) continue;
                if (e.getName().equals("xl/worksheets/sheet1.xml")) data = fill(new String(data, StandardCharsets.UTF_8), b, lines).getBytes(StandardCharsets.UTF_8);
                else if (e.getName().equals("[Content_Types].xml") || e.getName().equals("xl/_rels/workbook.xml.rels"))
                    data = new String(data, StandardCharsets.UTF_8).replaceAll("<(Override|Relationship)[^>]*calcChain[^>]*/>", "").getBytes(StandardCharsets.UTF_8);
                zip.putNextEntry(new ZipEntry(e.getName()));
                zip.write(data);
                zip.closeEntry();
            }
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
        return out.toByteArray();
    }

    private static String letter(int c) { return c > 26 ? "A" + (char) ('A' + c - 27) : "" + (char) ('A' + c - 1); }

    private static String fill(String xml, Book b, List<Line> lines) {
        int first = xml.indexOf("<row r=\"4\""), last = xml.indexOf("</sheetData>");
        var style = new HashMap<String, String>();
        Matcher m = Pattern.compile("<c r=\"([A-Z]+)4\"( s=\"\\d+\")?").matcher(xml.substring(first, xml.indexOf("</row>", first)));
        while (m.find()) style.put(m.group(1), m.group(2) == null ? "" : m.group(2));
        var rows = new StringBuilder();
        for (int i = 0; i < lines.size(); i++) {
            Line l = lines.get(i);
            int n = i + 4;
            var value = new TreeMap<Integer, BigDecimal>();
            l.sums().forEach((c, v) -> value.put(c - 'A' + 1, v));
            var sum = new HashMap<Integer, BigDecimal>();
            for (int c : new TreeSet<>(b.formulas().keySet())) sum.put(c, result(b, c, value, sum));
            rows.append("<row r=\"").append(n).append("\">");
            for (int c = 1; c <= b.columns(); c++) {
                String at = "<c r=\"" + letter(c) + n + "\"" + style.getOrDefault(letter(c), "");
                String text = switch (c) { case 2 -> DAY.format(l.day()); case 3 -> l.invoice(); case 4 -> l.name(); case 5 -> digits(l.nui()) ? null : l.nui(); case 6 -> digits(l.vat()) ? null : l.vat(); default -> null; };
                String num = c == 1 ? "" + (i + 1) : c == 5 && digits(l.nui()) ? l.nui().trim() : c == 6 && digits(l.vat()) ? l.vat().trim() : value.containsKey(c) ? value.get(c).toPlainString() : null;
                if (b.formulas().containsKey(c)) rows.append(at).append("><f>").append(b.formulas().get(c).formatted(n)).append("</f><v>").append(sum.get(c).toPlainString()).append("</v></c>");
                else if (num != null) rows.append(at).append("><v>").append(num).append("</v></c>");
                else if (text != null && !text.isBlank()) rows.append(at).append(" t=\"inlineStr\"><is><t xml:space=\"preserve\">").append(Xlsx.escape(text)).append("</t></is></c>");
            }
            rows.append("</row>");
        }
        return (xml.substring(0, first) + rows + xml.substring(last)).replaceFirst("<dimension ref=\"[^\"]*\"/>", "<dimension ref=\"A1:" + letter(b.columns()) + (lines.size() + 3) + "\"/>");
    }

    private static boolean digits(String s) { return s != null && s.trim().matches("\\d{1,10}") && (s.trim().length() == 1 || s.trim().charAt(0) != '0'); }

    private static BigDecimal result(Book b, int c, Map<Integer, BigDecimal> v, Map<Integer, BigDecimal> done) {
        java.util.function.BiFunction<Integer, Integer, BigDecimal> add = (from, to) -> { var t = BigDecimal.ZERO; for (int i = from; i <= to; i++) t = t.add(v.getOrDefault(i, BigDecimal.ZERO)); return t; };
        BigDecimal t = b == SALES ? switch (c) { case 11 -> add.apply(8, 10); case 18 -> add.apply(13, 17).multiply(new BigDecimal("0.18")); case 23 -> add.apply(19, 22).multiply(new BigDecimal("0.08")); default -> done.get(18).add(done.get(23)); }
                : switch (c) { case 19 -> add.apply(11, 18).multiply(new BigDecimal("0.18")); case 28 -> add.apply(20, 27).multiply(new BigDecimal("0.08")); default -> done.get(19).add(done.get(28)); };
        return t.signum() == 0 ? BigDecimal.ZERO : t;
    }
}
