package com.marketetos.core;

/** Numrat e ATK-së: NUI (81… ose 6…, ose numri personal) dhe numri i TVSH-së (3…). */
public final class TaxNumber {
    private TaxNumber() {}

    private static boolean number(String s, String pattern) { return s != null && s.trim().matches(pattern); }
    public static boolean nui(String s) { return number(s, "81\\d{7}|6\\d{8}|[12]\\d{9}"); }
    public static boolean vat(String s) { return number(s, "3\\d{8}"); }

    /** Teksti i pastër, pa hapësira; null kur është bosh. */
    public static String clean(String s) { return s == null || s.isBlank() ? null : s.replaceAll("\\s", ""); }

    /** I pastruar dhe i kontrolluar; bosh lejohet. */
    public static String nuiOrNull(String s) {
        String t = clean(s);
        if (t != null && !nui(t)) throw ApiException.bad("NUI «" + t + "» nuk është i rregullt: ka 9 shifra dhe fillon me 81 ose 6.");
        return t;
    }

    public static String vatOrNull(String s) {
        String t = clean(s);
        if (t != null && !vat(t)) throw ApiException.bad("Numri i TVSH-së «" + t + "» nuk është i rregullt: ka 9 shifra dhe fillon me 3.");
        return t;
    }
}
