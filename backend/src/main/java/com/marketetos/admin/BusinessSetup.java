package com.marketetos.admin;

import com.marketetos.core.Db;
import com.marketetos.core.Perm;
import org.springframework.stereotype.Component;

import java.util.*;

import static com.marketetos.core.Perm.*;

/** Krijon një market të ri bashkë me pronarin, pikën e parë të shitjes, arkën dhe rolet e gatshme. */
@Component
public class BusinessSetup {
    private final Db db;

    public BusinessSetup(Db db) { this.db = db; }

    private static final Map<String, Perm[]> ROLES = new LinkedHashMap<>();
    static {
        ROLES.put("Menaxher", new Perm[]{SELL, DISCOUNT, CREDIT, SALES_VIEW, SALES_VOID, SALES_REFUND, SHIFTS, PRODUCTS, PRICES, COSTS,
                STOCK_VIEW, STOCK, SUPPLY, SUPPLY_PAY, CUSTOMERS, EXPENSES, REPORTS, AUDIT});
        ROLES.put("Arkëtar", new Perm[]{SELL, CREDIT});
        ROLES.put("Depoist", new Perm[]{PRODUCTS, STOCK_VIEW, STOCK, SUPPLY});
        ROLES.put("Financier", new Perm[]{SALES_VIEW, SHIFTS, COSTS, SUPPLY_PAY, CUSTOMERS, EXPENSES, REPORTS});
    }

    public UUID create(String name, String phone, String address, String plan, java.time.LocalDate paidUntil,
                       String ownerName, String username, String passwordHash, boolean mustChange) {
        UUID b = db.one("insert into businesses (name, phone, address, plan, paid_until) values (:n, :p, :a, :l, :u) returning id",
                "n", name, "p", phone, "a", address, "l", plan, "u", paidUntil).id("id");
        db.exec("""
                insert into users (business_id, kind, username, full_name, phone, password_hash, must_change_password, all_stores, temp_until)
                values (:b, 'owner', :u, :n, :p, :h, :m, true, case when :m then now() + interval '3 days' end)""", "b", b, "u", username, "n", ownerName, "p", phone, "h", passwordHash, "m", mustChange);
        UUID s = db.one("insert into stores (business_id, name, address, phone) values (:b, :n, :a, :p) returning id",
                "b", b, "n", name, "a", address, "p", phone).id("id");
        db.exec("insert into registers (business_id, store_id, name) values (:b, :s, 'Arka 1')", "b", b, "s", s);
        ROLES.forEach((role, perms) -> db.exec("insert into roles (business_id, name, permissions) values (:b, :n, :p)",
                "b", b, "n", role, "p", Arrays.stream(perms).map(p -> p.key).toArray(String[]::new)));
        return b;
    }
}
