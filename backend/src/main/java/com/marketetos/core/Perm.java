package com.marketetos.core;

import java.util.Arrays;
import java.util.Set;
import java.util.TreeSet;
import java.util.stream.Collectors;

/** Të gjitha privilegjet e sistemit. Rolet janë vetëm grupe të këtyre; pronari mund të japë ose heqë secilën veç e veç. */
public enum Perm {
    SELL("pos.sell", "Arka", "Kryen shitje në arkë"),
    DISCOUNT("pos.discount", "Arka", "Jep zbritje dhe ndryshon çmimin në arkë"),
    CREDIT("pos.credit", "Arka", "Shet me borxh"),
    SALES_VIEW("sales.view", "Shitjet", "Sheh shitjet e të gjithë punëtorëve"),
    SALES_VOID("sales.void", "Shitjet", "Anulon shitje"),
    SALES_REFUND("sales.refund", "Shitjet", "Pranon kthime malli"),
    SHIFTS("shifts.manage", "Shitjet", "Sheh mbylljet dhe diferencat e arkës"),
    PRODUCTS("products.manage", "Produktet", "Shton, ndryshon dhe fshin produkte"),
    PRICES("products.price", "Produktet", "Ndryshon çmimin e shitjes"),
    COSTS("products.cost", "Produktet", "Sheh çmimin e blerjes dhe fitimin"),
    STOCK_VIEW("stock.view", "Stoku", "Sheh stokun dhe lëvizjet"),
    STOCK("stock.adjust", "Stoku", "Korrigjon stokun, inventarizon dhe transferon"),
    SUPPLY("supply.manage", "Furnizimi", "Porosit dhe pranon mall nga distributorët"),
    SUPPLY_PAY("supply.pay", "Furnizimi", "Paguan distributorët"),
    CUSTOMERS("customers.manage", "Klientët", "Menaxhon klientët dhe pranon pagesa borxhi"),
    EXPENSES("expenses.manage", "Financat", "Regjistron shpenzime"),
    REPORTS("reports.view", "Financat", "Sheh raportet dhe statistikat"),
    STAFF("staff.manage", "Administrimi", "Menaxhon punëtorët dhe privilegjet"),
    PAY("staff.pay", "Administrimi", "Sheh orët e punës, rrogat dhe paradhëniet"),
    AUDIT("audit.view", "Administrimi", "Sheh historinë e aktiviteteve"),
    SETTINGS("settings.manage", "Administrimi", "Ndryshon cilësimet e marketit");

    public final String key, group, label;

    Perm(String key, String group, String label) {
        this.key = key;
        this.group = group;
        this.label = label;
    }

    public static final Set<String> ALL = Arrays.stream(values()).map(p -> p.key).collect(Collectors.toCollection(TreeSet::new));
}
