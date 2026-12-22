package com.marketetos.core;

import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.namedparam.MapSqlParameterSource;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.stereotype.Component;

import java.sql.*;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.*;

/** SQL i drejtpërdrejtë me parametra me emër: {@code db.list("select ... where id = :id", "id", id)}. Kolonat kthehen në camelCase. */
@Component
public class Db {
    private final NamedParameterJdbcTemplate jdbc;

    public Db(NamedParameterJdbcTemplate jdbc) { this.jdbc = jdbc; }

    /** Rresht rezultati me lexim të tipizuar. */
    public static class Row extends LinkedHashMap<String, Object> {
        public UUID id(String k) { return (UUID) get(k); }
        public String str(String k) { return (String) get(k); }
        public java.math.BigDecimal num(String k) { return (java.math.BigDecimal) get(k); }
        public long lng(String k) { return ((Number) get(k)).longValue(); }
        public boolean bool(String k) { return Boolean.TRUE.equals(get(k)); }
        public Instant time(String k) { return (Instant) get(k); }
        @SuppressWarnings("unchecked") public List<String> strings(String k) { return (List<String>) get(k); }
    }

    private static final RowMapper<Row> MAPPER = (rs, n) -> {
        ResultSetMetaData md = rs.getMetaData();
        Row row = new Row();
        for (int i = 1; i <= md.getColumnCount(); i++) row.put(camel(md.getColumnLabel(i)), value(rs.getObject(i)));
        return row;
    };

    private static Object value(Object v) throws SQLException {
        if (v instanceof Timestamp t) return t.toInstant();
        if (v instanceof java.sql.Date d) return d.toLocalDate();
        if (v instanceof java.sql.Array a) return Arrays.asList((Object[]) a.getArray());
        return v;
    }

    private static String camel(String s) {
        if (s.indexOf('_') < 0) return s;
        StringBuilder b = new StringBuilder();
        boolean up = false;
        for (char c : s.toCharArray()) {
            if (c == '_') up = true;
            else { b.append(up ? Character.toUpperCase(c) : c); up = false; }
        }
        return b.toString();
    }

    private static MapSqlParameterSource params(Object[] kv) {
        var p = new MapSqlParameterSource();
        for (int i = 0; i < kv.length; i += 2) {
            Object v = kv[i + 1];
            String k = (String) kv[i];
            if (v instanceof Instant t) p.addValue(k, OffsetDateTime.ofInstant(t, ZoneOffset.UTC), Types.TIMESTAMP_WITH_TIMEZONE);
            else if (v instanceof UUID[] || v instanceof String[]) p.addValue(k, v, Types.ARRAY);
            else p.addValue(k, v);
        }
        return p;
    }

    public List<Row> list(String sql, Object... kv) { return jdbc.query(sql, params(kv), MAPPER); }

    public Optional<Row> find(String sql, Object... kv) { return list(sql, kv).stream().findFirst(); }

    public Row one(String sql, Object... kv) {
        return find(sql, kv).orElseThrow(() -> ApiException.notFound("E dhëna nuk u gjet."));
    }

    /** Lexon rreshtat një nga një, pa i mbajtur të gjithë në memorie; brenda një transaksioni. */
    public void each(String sql, java.util.function.Consumer<String> row) {
        var plain = new org.springframework.jdbc.core.JdbcTemplate(jdbc.getJdbcTemplate().getDataSource());
        plain.setFetchSize(500);
        plain.query(sql, rs -> { row.accept(rs.getString(1)); });
    }

    public int exec(String sql, Object... kv) { return jdbc.update(sql, params(kv)); }
}
