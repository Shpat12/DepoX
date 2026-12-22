package com.marketetos.finance;

import java.io.*;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.*;
import java.util.zip.*;

/** Skedar Excel (.xlsx) me tabela të thjeshta. Teksti ruhet si tekst, prandaj Excel nuk e ekzekuton kurrë si formulë. */
class Xlsx {
    class Sheet {
        private final String name;
        private final int[] width;
        private final StringBuilder rows = new StringBuilder();
        private int n = 0;

        private Sheet(String name, String... heads) {
            this.name = name;
            width = Arrays.stream(heads).mapToInt(h -> h.length() + 3).toArray();
            add(true, (Object[]) heads);
        }

        void row(Object... cells) { add(false, cells); }

        private void add(boolean head, Object... cells) {
            rows.append("<row r=\"").append(++n).append("\">");
            for (int i = 0; i < cells.length; i++) {
                Object v = cells[i];
                if (v == null || "".equals(v)) continue;
                String at = "<c r=\"" + (char) ('A' + i) + n + "\"";
                switch (v) {
                    case LocalDate d -> rows.append(at).append(" s=\"3\"><v>").append(ChronoUnit.DAYS.between(LocalDate.of(1899, 12, 30), d)).append("</v></c>");
                    case BigDecimal b -> rows.append(at).append(" s=\"2\"><v>").append(b.toPlainString()).append("</v></c>");
                    case Number b -> rows.append(at).append("><v>").append(b).append("</v></c>");
                    default -> rows.append(at).append(head ? " s=\"1\"" : "").append(" t=\"inlineStr\"><is><t xml:space=\"preserve\">").append(escape(v.toString())).append("</t></is></c>");
                }
                if (cells.length > 1) width[i] = Math.clamp(v.toString().length() + 3, width[i], 45);
            }
            rows.append("</row>");
        }

        private String xml() {
            var cols = new StringBuilder();
            for (int i = 0; i < width.length; i++) cols.append("<col min=\"").append(i + 1).append("\" max=\"").append(i + 1).append("\" width=\"").append(width[i]).append("\" customWidth=\"1\"/>");
            return HEAD + "<worksheet xmlns=\"" + MAIN + "\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><cols>" + cols + "</cols><sheetData>" + rows + "</sheetData></worksheet>";
        }
    }

    private static final String HEAD = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>", MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
            REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", PKG = "http://schemas.openxmlformats.org/package/2006/", TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.";
    private final List<Sheet> sheets = new ArrayList<>();

    Sheet sheet(String name, String... heads) {
        var s = new Sheet(name, heads);
        sheets.add(s);
        return s;
    }

    private static String escape(String s) {
        return s.replaceAll("[^\\x09\\x0A\\x0D\\x20-\\uD7FF\\uE000-\\uFFFD\\x{10000}-\\x{10FFFF}]", "").replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
    }

    byte[] bytes() {
        var types = new StringBuilder(HEAD + "<Types xmlns=\"" + PKG + "content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
                + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"" + TYPE + "sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"" + TYPE + "styles+xml\"/>");
        var book = new StringBuilder(HEAD + "<workbook xmlns=\"" + MAIN + "\" xmlns:r=\"" + REL + "\"><sheets>");
        var rels = new StringBuilder(HEAD + "<Relationships xmlns=\"" + PKG + "relationships\">");
        for (int i = 1; i <= sheets.size(); i++) {
            types.append("<Override PartName=\"/xl/worksheets/sheet").append(i).append(".xml\" ContentType=\"").append(TYPE).append("worksheet+xml\"/>");
            book.append("<sheet name=\"").append(sheets.get(i - 1).name).append("\" sheetId=\"").append(i).append("\" r:id=\"r").append(i).append("\"/>");
            rels.append("<Relationship Id=\"r").append(i).append("\" Type=\"").append(REL).append("/worksheet\" Target=\"worksheets/sheet").append(i).append(".xml\"/>");
        }
        rels.append("<Relationship Id=\"s\" Type=\"").append(REL).append("/styles\" Target=\"styles.xml\"/></Relationships>");
        String styles = HEAD + "<styleSheet xmlns=\"" + MAIN + "\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"dd\\.mm\\.yyyy\"/></numFmts><fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
                + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellStyleXfs count=\"1\"><xf/></cellStyleXfs>"
                + "<cellXfs count=\"4\"><xf/><xf fontId=\"1\" applyFont=\"1\"/><xf numFmtId=\"4\" applyNumberFormat=\"1\"/><xf numFmtId=\"164\" applyNumberFormat=\"1\"/></cellXfs></styleSheet>";
        var out = new ByteArrayOutputStream();
        try (var zip = new ZipOutputStream(out)) {
            put(zip, "[Content_Types].xml", types + "</Types>");
            put(zip, "_rels/.rels", HEAD + "<Relationships xmlns=\"" + PKG + "relationships\"><Relationship Id=\"b\" Type=\"" + REL + "/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>");
            put(zip, "xl/workbook.xml", book + "</sheets></workbook>");
            put(zip, "xl/_rels/workbook.xml.rels", rels.toString());
            put(zip, "xl/styles.xml", styles);
            for (int i = 0; i < sheets.size(); i++) put(zip, "xl/worksheets/sheet" + (i + 1) + ".xml", sheets.get(i).xml());
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
        return out.toByteArray();
    }

    private static void put(ZipOutputStream zip, String name, String xml) throws IOException {
        zip.putNextEntry(new ZipEntry(name));
        zip.write(xml.getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }
}
