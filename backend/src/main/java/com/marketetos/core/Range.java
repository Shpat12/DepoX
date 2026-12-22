package com.marketetos.core;

import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;

/** Interval ditësh sipas orës lokale të marketit (jo UTC), që «sot» të jetë vërtet sot. */
public record Range(LocalDate from, LocalDate to) {
    public static Range of(LocalDate from, LocalDate to) {
        LocalDate today = today();
        LocalDate f = from == null ? today : from, t = to == null ? f.isAfter(today) ? f : today : to;
        if (t.isBefore(f)) throw ApiException.bad("Data e fundit është para datës së fillimit.");
        if (f.plusDays(1100).isBefore(t)) throw ApiException.bad("Periudha është shumë e gjatë.");
        return new Range(f, t);
    }

    public static LocalDate today() { return day(Instant.now()); }

    public static LocalDate day(Instant at) { return LocalDate.ofInstant(at, ZoneId.of(Ctx.user().timezone())); }

    /** Kusht SQL për një kolonë timestamptz; kërkon parametrat :from, :to dhe :tz. */
    public static String on(String col) {
        return " " + col + " >= (:from::date)::timestamp at time zone :tz and " + col + " < (:to::date + 1)::timestamp at time zone :tz ";
    }

    public static String tz() { return Ctx.user().timezone(); }
}
