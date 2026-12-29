package com.marketetos.staff;

import com.marketetos.core.*;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.*;
import java.util.*;

/** Orët e punës dhe rrogat. Çdo punëtor shënon vetëm hyrjen dhe daljen e vet; rrogat i sheh vetëm kush ka të drejtën «staff.pay». */
@RestController
@RequestMapping("/api/staff")
@Transactional
public class HoursController {
    private static final Duration LONG = Duration.ofHours(16);
    private final Db db;
    private final Once once;
    private final Audit audit;

    public HoursController(Db db, Once once, Audit audit) {
        this.db = db;
        this.once = once;
        this.audit = audit;
    }

    public record Clock(@NotNull UUID id, @NotNull Boolean in, @NotNull UUID storeId) {}
    public record Hours(@NotNull UUID id, @NotNull UUID userId, @NotNull UUID storeId, @NotNull Instant startedAt, @NotNull Instant endedAt, @Size(max = 200) String note) {}
    public record Pay(@Pattern(regexp = "month|hour") String kind, @Positive @Digits(integer = 6, fraction = 2) BigDecimal amount) {}

    private Object[] month(LocalDate month, Object... more) {
        LocalDate first = (month == null ? Range.today() : month).withDayOfMonth(1);
        var p = new ArrayList<Object>(List.of("from", first, "to", first.plusMonths(1).minusDays(1), "tz", Range.tz()));
        p.addAll(Arrays.asList(more));
        return p.toArray();
    }

    /** Puna ime: a jam brenda tani, dhe sa orë këtë muaj. */
    @Access
    @GetMapping("/clock")
    public Map<String, Object> mine() {
        var out = new LinkedHashMap<String, Object>();
        out.put("since", db.find("select started_at from work_hours where user_id = :u and ended_at is null and deleted_at is null", "u", Ctx.user().id()).map(r -> r.get("startedAt")).orElse(null));
        out.put("minutes", db.one("select coalesce(round(sum(extract(epoch from ended_at - started_at)) / 60), 0)::bigint as m from work_hours where user_id = :u and ended_at is not null and deleted_at is null and " + Range.on("started_at"), month(null, "u", Ctx.user().id())).get("m"));
        return out;
    }

    @Access
    @PostMapping("/clock")
    public Map<String, Object> clock(@Valid @RequestBody Clock in) {
        return once.run(() -> {
            UUID me = Ctx.user().id();
            Ctx.store(in.storeId());
            db.one("select id from users where id = :u for no key update", "u", me); // dy pajisje njëherësh
            var open = db.find("select id, started_at from work_hours where user_id = :u and ended_at is null and deleted_at is null", "u", me);
            Instant at = Once.at();
            if (in.in()) {
                if (open.isPresent()) return Map.of("since", open.get().get("startedAt").toString());
                db.exec("insert into work_hours (id, store_id, user_id, started_at) values (:id, :s, :u, :at) on conflict (id) do nothing", "id", in.id(), "s", in.storeId(), "u", me, "at", at);
                audit.log("work.in", in.storeId(), me, "Filloi punën");
                return Map.of("since", at.toString());
            }
            var w = open.orElseThrow(() -> ApiException.conflict("Hyrja në punë nuk është shënuar. Tregojani pronarit që t'i shtojë orët."));
            if (!at.isAfter(w.time("startedAt"))) at = w.time("startedAt").plusSeconds(1);
            db.exec("update work_hours set ended_at = :at where id = :id", "at", at, "id", w.id("id"));
            long minutes = Math.round(Duration.between(w.time("startedAt"), at).toMillis() / 60000.0);
            audit.log("work.out", in.storeId(), me, "Mbaroi punën, " + minutes / 60 + " orë " + minutes % 60 + " min");
            return Map.of("minutes", minutes);
        });
    }

    // ── Pronari ──

    /** Çdo punëtor në një muaj: orët, sa i takon, sa ka marrë. */
    @Access(Perm.PAY)
    @GetMapping("/pay")
    public List<Db.Row> pay(@RequestParam LocalDate month) {
        var rows = db.list("select u.id, u.full_name as name, u.active, p.kind, p.amount, coalesce(h.minutes, 0) as minutes, coalesce(h.open, 0) > 0 as open, coalesce(h.long, 0) as long, coalesce(e.advance, 0) as advance, coalesce(e.wage, 0) as wage"
                        + " from users u left join staff_pay p on p.user_id = u.id left join (select user_id, round(sum(extract(epoch from ended_at - started_at)) / 60)::bigint as minutes, count(*) filter (where ended_at is null) as open,"
                        + " count(*) filter (where coalesce(ended_at, now()) - started_at > make_interval(hours => " + LONG.toHours() + ")) as long from work_hours where deleted_at is null and " + Range.on("started_at") + " group by 1) h on h.user_id = u.id"
                        + " left join (select staff_id, sum(amount) filter (where staff_kind = 'advance') as advance, sum(amount) filter (where staff_kind = 'wage') as wage from expenses where deleted_at is null and staff_id is not null and for_month = :from::date group by 1) e on e.staff_id = u.id"
                        + " where u.kind = 'staff' and (u.active or h.minutes is not null or e.staff_id is not null) order by u.full_name", month(month));
        for (var r : rows) {
            if (r.get("kind") == null) continue;
            BigDecimal due = r.str("kind").equals("month") ? r.num("amount") : r.num("amount").multiply(BigDecimal.valueOf(r.lng("minutes"))).divide(BigDecimal.valueOf(60), 2, RoundingMode.HALF_UP);
            r.put("due", due);
            r.put("left", due.subtract(r.num("advance")).subtract(r.num("wage")));
        }
        return rows;
    }

    @Access(Perm.PAY)
    @GetMapping("/{id}/hours")
    public Map<String, Object> hours(@PathVariable UUID id, @RequestParam LocalDate month) {
        var u = db.one("select id, full_name as name from users where id = :u", "u", id);
        var out = new LinkedHashMap<String, Object>(u);
        out.put("hours", db.list("select h.id, h.started_at, h.ended_at, h.note, s.name as store, h.store_id, e.full_name as edited_by from work_hours h join stores s on s.id = h.store_id left join users e on e.id = h.edited_by"
                + " where h.user_id = :u and h.deleted_at is null and " + Range.on("h.started_at") + " order by h.started_at desc", month(month, "u", id)));
        out.put("payments", db.list("select id, amount, method, spent_on, staff_kind, note from expenses where staff_id = :u and for_month = :from::date and deleted_at is null order by created_at desc", month(month, "u", id)));
        return out;
    }

    /** Pagesa e dakorduar; bosh e heq. */
    @Access(Perm.PAY)
    @PutMapping("/{id}/pay")
    public Map<String, Object> agree(@PathVariable UUID id, @Valid @RequestBody Pay in) {
        String name = db.one("select full_name from users where id = :u and kind = 'staff'", "u", id).str("fullName");
        if ((in.kind() == null) != (in.amount() == null)) throw ApiException.bad("Shkruani shumën dhe mënyrën.");
        if (in.kind() == null) db.exec("delete from staff_pay where user_id = :u", "u", id);
        else db.exec("insert into staff_pay (user_id, kind, amount) values (:u, :k, :a) on conflict (user_id) do update set kind = excluded.kind, amount = excluded.amount, updated_at = now()", "u", id, "k", in.kind(), "a", in.amount());
        audit.log("staff.pay", null, id, in.kind() == null ? "Hoqi rrogën e " + name : "Rroga e " + name + ": " + Money.fmt(in.amount()) + (in.kind().equals("month") ? " në muaj" : " në orë"));
        return Map.of("ok", true);
    }

    private void check(Hours in, UUID except) {
        Ctx.store(in.storeId());
        if (!in.endedAt().isAfter(in.startedAt())) throw ApiException.bad("Dalja duhet të jetë pas hyrjes.");
        if (Duration.between(in.startedAt(), in.endedAt()).compareTo(Duration.ofHours(24)) > 0) throw ApiException.bad("Një ditë pune nuk mund të jetë më e gjatë se 24 orë.");
        if (in.endedAt().isAfter(Instant.now().plusSeconds(60))) throw ApiException.bad("Dalja është në të ardhmen.");
        if (db.find("select id from work_hours where user_id = :u and deleted_at is null and id <> :x and started_at < :e and coalesce(ended_at, now()) > :s limit 1", "u", in.userId(), "x", except, "s", in.startedAt(), "e", in.endedAt()).isPresent())
            throw ApiException.conflict("Këto orë mbivendosen me orë që janë shënuar tashmë.");
    }

    private static String span(Hours in) {
        long m = Duration.between(in.startedAt(), in.endedAt()).toMinutes();
        return java.time.format.DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm").format(in.startedAt().atZone(ZoneId.of(Range.tz()))) + ", " + m / 60 + " orë " + m % 60 + " min";
    }

    @Access(Perm.PAY)
    @PostMapping("/hours")
    public Map<String, Object> add(@Valid @RequestBody Hours in) {
        String name = db.one("select full_name from users where id = :u and kind = 'staff' for no key update", "u", in.userId()).str("fullName");
        if (db.find("select id from work_hours where id = :id", "id", in.id()).isPresent()) return Map.of("id", in.id());
        check(in, in.id());
        db.exec("insert into work_hours (id, store_id, user_id, started_at, ended_at, note, edited_by) values (:id, :s, :u, :a, :b, :n, :e)", "id", in.id(), "s", in.storeId(), "u", in.userId(), "a", in.startedAt(), "b", in.endedAt(), "n", in.note(), "e", Ctx.user().id());
        audit.log("work.edit", in.storeId(), in.userId(), "Shtoi orë për " + name + ": " + span(in));
        return Map.of("id", in.id());
    }

    @Access(Perm.PAY)
    @PutMapping("/hours/{id}")
    public Map<String, Object> edit(@PathVariable UUID id, @Valid @RequestBody Hours in) {
        String name = db.one("select full_name from users where id = :u and kind = 'staff' for no key update", "u", in.userId()).str("fullName");
        check(in, id);
        if (db.exec("update work_hours set started_at = :a, ended_at = :b, note = :n, edited_by = :e where id = :id and user_id = :u and deleted_at is null", "a", in.startedAt(), "b", in.endedAt(), "n", in.note(), "e", Ctx.user().id(), "id", id, "u", in.userId()) == 0) throw ApiException.notFound("Orët nuk u gjetën.");
        audit.log("work.edit", in.storeId(), in.userId(), "Ndryshoi orët e " + name + ": " + span(in));
        return Map.of("ok", true);
    }

    @Access(Perm.PAY)
    @DeleteMapping("/hours/{id}")
    public Map<String, Object> remove(@PathVariable UUID id) {
        return once.run(() -> {
            var h = db.one("update work_hours h set deleted_at = now(), edited_by = :e from users u where h.id = :id and u.id = h.user_id and h.deleted_at is null returning h.store_id, h.user_id, u.full_name", "e", Ctx.user().id(), "id", id);
            audit.log("work.edit", h.id("storeId"), h.id("userId"), "Fshiu një ditë pune të " + h.str("fullName"));
            return Map.of("ok", true);
        });
    }
}
