package com.marketetos.fiscal;

import com.marketetos.core.*;
import jakarta.validation.constraints.*;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.X509EncodedKeySpec;
import java.time.Instant;
import java.util.*;

/**
 * Kuponët fiskalë të Kosovës (ATK). Kuponi krijohet dhe nënshkruhet në pajisjen e arkës, sepse çelësi privat nuk lejohet të dalë prej saj
 * dhe sepse arka duhet të punojë pa internet. Serveri e verifikon, e ruan dhe e dërgon te ATK-ja.
 */
@Service
public class FiscalService {
    public static final int SALE = 1, CANCEL = 2, RETURN = 3;

    public record Coupon(@NotNull UUID id, @NotNull UUID registerId, @Positive long no, @PositiveOrZero long reference, @NotBlank @Size(max = 16) String verificationNo,
                         @NotNull BigDecimal total, @NotNull BigDecimal vat, @NotNull @Pattern(regexp = "test|live") String mode, @NotNull Instant issuedAt,
                         @NotBlank @Size(max = 400_000) String details, @NotBlank @Size(max = 200) String signature, @NotBlank @Size(max = 3000) String qr,
                         @Positive Integer dayNo, Long branch, Long pos, boolean offline, Boolean printed) {}

    /** Shitjet «x» që duhej të kishin kupon dhe nuk kanë: vetëm që kur pika lëshon kuponë. */
    public static final String MISSING = " x.total > 0 and x.status = 'completed' and x.sold_at >= least((select min(fiscal_at) from registers g where g.store_id = x.store_id), (select min(issued_at) from fiscal_coupons c where c.store_id = x.store_id))"
            + " and not exists (select from fiscal_coupons c where c.sale_id = x.id and c.type = 1) ";

    private final Db db;
    private final Audit audit;

    public FiscalService(Db db, Audit audit) {
        this.db = db;
        this.audit = audit;
    }

    /** Shitja ka ndodhur dhe kuponi i është dhënë klientit, prandaj një kupon me gabim ruhet dhe shënohet, por shitjen nuk e ndal. */
    public void keep(Coupon c, int type, UUID store, UUID sale, UUID returned, BigDecimal total, boolean late) {
        if (c == null) return;
        var reg = db.find("select r.fiscal_key, r.fiscal_mode, s.id as store_id from registers r join stores s on s.id = r.store_id where r.id = :r", "r", c.registerId());
        String error = reg.isEmpty() || !reg.get().id("storeId").equals(store) ? "Arka e kuponit i takon një pike tjetër."
                : reg.get().str("fiscalKey") == null || !c.mode().equals(reg.get().str("fiscalMode")) ? "Kjo arkë nuk është regjistruar për kupon fiskal."
                : !verify(reg.get().str("fiscalKey"), c.details(), c.signature()) ? "Nënshkrimi i kuponit nuk përputhet me çelësin e arkës."
                : c.total().compareTo(total) != 0 ? "Totali i kuponit nuk përputhet me shitjen." : null;
        int n = reg.isEmpty() ? 0 : db.exec("""
                insert into fiscal_coupons (id, store_id, register_id, sale_id, return_id, type, coupon_no, reference_no, verification_no, total, vat, details, signature, qr, mode, issued_at, status, error, day_no, branch, pos, offline, printed)
                values (:id, :s, :r, :sale, :ret, :t, :no, :ref, :ver, :total, :vat, :d, :sig, :qr, :m, :at, :st, :e, :day, :br, :pos, :off, :pr) on conflict do nothing""",
                "id", c.id(), "s", store, "r", c.registerId(), "sale", sale, "ret", returned, "t", type, "no", c.no(), "ref", c.reference(), "ver", c.verificationNo(), "total", c.total(), "vat", c.vat(),
                "d", c.details(), "sig", c.signature(), "qr", c.qr(), "m", c.mode(), "at", c.issuedAt(), "st", error == null ? "pending" : "failed", "e", error,
                "day", c.dayNo(), "br", c.branch(), "pos", c.pos(), "off", late || c.offline(), "pr", !Boolean.FALSE.equals(c.printed()));
        if (n == 0) error = "numri i kuponit " + c.no() + " është përdorur më parë";
        if (error != null) audit.log("fiscal.error", store, sale, "Kuponi fiskal " + c.no() + " ka gabim: " + error);
    }

    /** Me kuponin fiskal të ndezur asnjë shitje nuk kryhet pa të; ajo që ka ndodhur pa internet nuk humbet, por shihet te «Shitje pa kupon». */
    public void required(Coupon c, BigDecimal total, boolean late) {
        if (c == null && !late && total.signum() > 0 && "live".equals(db.one("select fiscal_mode from businesses where id = current_business()").str("fiscalMode")))
            throw new ApiException(409, "coupon_required", "Kjo pajisje nuk është regjistruar për kupon fiskal, prandaj nuk mund të shesë. Regjistrojeni te Cilësimet.");
    }

    /** Anulimi dhe kthimi ndjekin kuponin e shitjes: kur ATK-ja e ka marrë, duhet edhe kuponi i tyre; kur e ka refuzuar, nuk ka çka t'i anulohet. */
    public void followUp(Coupon c, UUID sale, boolean whole, boolean late) {
        var sold = db.find("select status, coupon_no from fiscal_coupons where sale_id = :s and type = 1 and status <> 'replaced' order by issued_at desc limit 1", "s", sale);
        if (sold.isEmpty() || c != null || late) return;
        if (sold.get().str("status").equals("failed")) {
            if (!whole) throw ApiException.conflict("Kuponin e kësaj shitjeje ATK-ja nuk e ka pranuar. Rregullojeni fillimisht te shitja, pastaj kthejeni mallin.");
            db.exec("update fiscal_coupons set status = 'replaced' where sale_id = :s and status = 'failed'", "s", sale);
        } else throw ApiException.conflict("Kjo shitje ka kupon fiskal. Kthimin ose anulimin bëjeni në një arkë të regjistruar për kupon fiskal.");
    }

    static PublicKey key(String pem) {
        try {
            byte[] der = Base64.getDecoder().decode(pem.replaceAll("-----[A-Z ]+-----|\\s", ""));
            var k = KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(der));
            if (((java.security.interfaces.ECPublicKey) k).getParams().getOrder().bitLength() != 256) throw new InvalidKeyException();
            return k;
        } catch (GeneralSecurityException | IllegalArgumentException e) {
            throw ApiException.bad("Çelësi publik i arkës është i pavlefshëm.");
        }
    }

    /** ATK-ja nënshkruan tekstin Base64 të kuponit, jo bajtët e papërpunuar. */
    static boolean verify(String pem, String details, String signature) {
        try {
            var s = Signature.getInstance("SHA256withECDSA");
            s.initVerify(key(pem));
            s.update(details.getBytes(StandardCharsets.US_ASCII));
            return s.verify(Base64.getDecoder().decode(signature));
        } catch (GeneralSecurityException | IllegalArgumentException e) {
            return false;
        }
    }
}
