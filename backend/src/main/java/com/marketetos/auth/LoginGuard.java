package com.marketetos.auth;

import com.marketetos.core.ApiException;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Kufiri i tentimeve për fjalëkalim. Numërohet para kontrollit të fjalëkalimit, që tentimet paralele të mos e anashkalojnë.
 * Kufiri i ngushtë vlen për çiftin llogari + IP: një i huaj nuk e bllokon dot pronarin që kyçet nga vendi i vet.
 */
@Component
public class LoginGuard {
    static final int PER_ACCOUNT = 8, PER_IP = 40;
    private static final long WINDOW = 10 * 60_000L;
    private record Count(int n, long until) {}
    private final Map<String, Count> counts = new ConcurrentHashMap<>();

    /** Kthen true vetëm herën e parë që llogaria bllokohet nga kjo IP, që të shënohet një herë në histori. */
    public boolean attempt(String ip, String account) {
        String from = network(ip);
        int byIp = add(from), byAccount = add(key(from, account));
        if (byAccount == PER_ACCOUNT + 1) return true;
        if (byAccount > PER_ACCOUNT || byIp > PER_IP) throw locked();
        return false;
    }

    public void success(String ip, String account) {
        counts.remove(key(network(ip), account));
        known(ip);
    }

    /** Fjalëkalimi ishte i saktë, por mungon kodi: nuk numërohet si tentim i gabuar i gjithë rrjetit të marketit. */
    void known(String ip) { counts.computeIfPresent(network(ip), (k, c) -> c.n() <= 1 ? null : new Count(c.n() - 1, c.until())); }

    public static ApiException locked() { return new ApiException(429, "locked", "Shumë tentime të gabuara. Provoni përsëri pas 10 minutash."); }

    /** Kufi i thjeshtë për një kërkesë që nuk ka «sukses», p.sh. dërgimi i email-eve. */
    void limit(String key, int max, long window) {
        if (add(key, window) > max) throw new ApiException(429, "locked", "Shumë kërkesa. Provoni përsëri më vonë.");
    }

    private int add(String key) { return add(key, WINDOW); }

    private int add(String key, long window) {
        long now = System.currentTimeMillis();
        return counts.merge(key, new Count(1, now + window), (old, one) -> old.until() < now ? one : new Count(old.n() + 1, old.until())).n();
    }

    private static String key(String from, String account) { return from + "|" + account.toLowerCase(); }

    /** Një lidhje IPv6 merr zakonisht një rrjet të tërë /64, prandaj ai numërohet si një vend i vetëm. */
    static String network(String ip) {
        if (ip == null || !ip.contains(":")) return String.valueOf(ip);
        try {
            byte[] b = java.net.InetAddress.getByName(ip.replaceAll("[\\[\\]]|%.*", "")).getAddress();
            return b.length == 4 ? java.util.HexFormat.of().formatHex(b) : java.util.HexFormat.of().formatHex(b, 0, 8);
        } catch (java.net.UnknownHostException e) {
            return ip;
        }
    }

    @Scheduled(fixedDelay = 60_000)
    void cleanup() {
        long now = System.currentTimeMillis();
        counts.values().removeIf(c -> c.until() < now);
    }
}
