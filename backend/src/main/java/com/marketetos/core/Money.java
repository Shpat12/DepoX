package com.marketetos.core;

import java.math.BigDecimal;
import java.math.RoundingMode;

public final class Money {
    private Money() {}

    public static final BigDecimal ZERO = new BigDecimal("0.00");
    private static final BigDecimal HUNDRED = new BigDecimal(100);

    public static BigDecimal round(BigDecimal v) { return v.setScale(2, RoundingMode.HALF_UP); }

    public static BigDecimal nz(BigDecimal v) { return v == null ? ZERO : v; }

    /** TVSH-ja e përfshirë në një shumë bruto. */
    public static BigDecimal vatOf(BigDecimal gross, BigDecimal rate) {
        return gross.multiply(rate).divide(HUNDRED.add(rate), 2, RoundingMode.HALF_UP);
    }

    /** Kosto pa TVSH e një rreshti; çmimi i blerjes ruhet me TVSH. */
    public static BigDecimal costOf(BigDecimal qty, BigDecimal unitCost, BigDecimal rate) {
        return qty.multiply(unitCost).multiply(HUNDRED).divide(HUNDRED.add(rate), 2, RoundingMode.HALF_UP);
    }

    public static String fmt(BigDecimal v) { return round(v).toPlainString().replace('.', ',') + " €"; }

    public static String qty(BigDecimal v) { return v.signum() == 0 ? "0" : v.stripTrailingZeros().toPlainString(); }
}
