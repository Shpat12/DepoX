package com.marketetos.copy;

import java.util.*;

/** Hap për provat listën e tabelave të kopjes. */
public final class CopyTables {
    private CopyTables() {}

    public static Set<String> all() {
        var s = new HashSet<>(MarketCopy.TABLES);
        s.addAll(MarketCopy.LEFT_OUT);
        return s;
    }

    public static List<String> kept() { return MarketCopy.TABLES; }

    public static List<String> reversed() {
        var l = new ArrayList<>(MarketCopy.TABLES);
        l.addAll(MarketCopy.LEFT_OUT);
        Collections.reverse(l);
        return l;
    }
}
