package com.marketetos.core;

import java.util.Arrays;
import java.util.UUID;

/** Përdoruesi i kërkesës aktuale. Transaksionet lexojnë nga këtu se cilit market i përkasin. */
public final class Ctx {
    private static final ThreadLocal<CurrentUser> USER = new ThreadLocal<>();

    private Ctx() {}

    public static void set(CurrentUser u) { USER.set(u); }

    public static void clear() { USER.remove(); }

    public static CurrentUser orNull() { return USER.get(); }

    public static CurrentUser user() {
        CurrentUser u = USER.get();
        if (u == null) throw ApiException.unauthorized();
        return u;
    }

    public static boolean can(Perm p) { return user().can(p); }

    public static void require(Perm... any) {
        if (Arrays.stream(any).noneMatch(Ctx::can)) throw ApiException.forbidden("Nuk keni leje për këtë veprim.");
    }

    public static UUID store(UUID storeId) {
        if (storeId == null) throw ApiException.bad("Zgjidhni pikën e shitjes.");
        if (!user().stores().contains(storeId)) throw ApiException.forbidden("Nuk keni qasje në këtë pikë shitjeje.");
        return storeId;
    }

    /** Pikat për raporte: njëra e zgjedhur, ose të gjitha ato ku përdoruesi ka qasje. */
    public static UUID[] stores(UUID storeId) {
        return storeId != null ? new UUID[]{store(storeId)} : user().stores().toArray(UUID[]::new);
    }
}
