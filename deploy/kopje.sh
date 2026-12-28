#!/bin/sh
# Kopjet rezervë të serverit. Pa argument: puna e vazhdueshme e shërbimit «backup».
#   kopje celesat              krijon çelësat e rikthimit (një herë)
#   kopje tani                 bën një kopje tani dhe e provon
#   kopje lista                tregon kopjet
#   kopje rikthe SKEDARI       kthen databazën nga një kopje e natës
#   kopje ne-kohe "KOHA"       krijon kopje të databazës siç ishte në atë çast, p.sh. "2026-12-22 14:35"
set -eu
umask 077
D=${BACKUP_DIR:-/backups} W=${WAL_DIR:-/wal} K=${KEYS_DIR:-/keys} J=${OFFSITE_DIR:-/jashte} DB=${PGDATABASE:-marketetos}
H=${LOG_KEYS_DIR:-/historia} SOCK=${SOCKET_DIR:-/var/run/postgresql} DAILY=7 WEEKLY=4 MONTHLY=12 BASES=2
export PGCONNECT_TIMEOUT=10
mkdir -p "$D/ditore" "$D/javore" "$D/mujore" "$D/fotot" "$D/vazhdimi/wal" "$K"
root() { psql -h "$SOCK" -U postgres -v ON_ERROR_STOP=1 -qAt "$@"; }
say() { echo "$(date '+%F %T') $*"; }

# Gjendja shihet nga Super Admin-i në aplikacion. Kur tabela ende nuk ekziston, mjafton log-u.
note() { # lloji po/jo bajtë mesazhi
  say "$1: $2 $4"
  root -d "$DB" -v k="$1" -v o="$2" -v b="$3" -v m="$4" >/dev/null 2>&1 <<'SQL' || true
insert into backup_log (kind, ok, bytes, message) values (:'k', :'o' = 'po', :b, left(:'m', 300));
delete from backup_log where at < now() - interval '90 days';
SQL
}

locked() { [ -s "$K/publik.txt" ]; }
ext() { if locked; then echo .age; fi; }
# Mbyll çka vjen nga hyrja; shkruhet fillimisht si .part, që një kopje e ndërprerë të mos merret për të plotë.
close() { if locked; then age -R "$K/publik.txt" >"$1.part"; else cat >"$1.part"; fi && mv "$1.part" "$1"; }
open() {
  case "$1" in
    *.age) if [ -s "$K/server.txt" ]; then age -d -i "$K/server.txt" "$1"; else age -d -i "$K/rikthimi.txt" "$1"; fi ;;
    *) cat "$1" ;;
  esac
}
size() { wc -c <"$1" | tr -d ' '; }
# Mban vetëm n skedarët e fundit që i përgjigjen modelit.
prune() { ls -1 "$1" 2>/dev/null | grep -E "$2" | sort -r | tail -n +$(($3 + 1)) | while read -r f; do rm -rf "${1:?}/${f:?}"; done; }

sales() { root -d "$1" -c 'select count(*) from sales'; }

dump() {
  local f before ok
  f="$D/ditore/marketetos-$(date +%Y%m%d-%H%M%S).dump$(ext)"
  before=$(sales "$DB") || { note databaza jo 0 "Databaza nuk përgjigjet"; return 1; }
  # Fotot ruhen veçmas, secila një herë.
  if ! { pg_dump -h "$SOCK" -U postgres -Fc --exclude-table-data=purchase_files --exclude-table-data=sessions "$DB" || touch "$D/.deshtoi"; } | close "$f" || [ -e "$D/.deshtoi" ]; then
    rm -f "$D/.deshtoi" "$f"; note databaza jo 0 "Kopja nuk u bë"; return 1
  fi
  # Një kopje që nuk rikthehet nuk është kopje: hapet vërtet, në një databazë prove.
  root -d postgres -c 'drop database if exists kopje_prove' -c 'create database kopje_prove'
  if open "$f" | pg_restore -h "$SOCK" -U postgres -d kopje_prove --exit-on-error && [ "$(sales kopje_prove)" -ge "$before" ]; then ok=po; else ok=jo; fi
  root -d postgres -c 'drop database if exists kopje_prove'
  if [ $ok = jo ]; then rm -f "$f"; note databaza jo 0 "Kopja u bë, por nuk u rikthye dot në provë"; return 1; fi
  if [ "$(date +%u)" = 7 ] || [ -z "$(ls "$D/javore")" ]; then cp "$f" "$D/javore/"; fi
  if [ "$(date +%d)" = 01 ] || [ -z "$(ls "$D/mujore")" ]; then cp "$f" "$D/mujore/"; fi
  note databaza po "$(size "$f")" "$before shitje, e provuar$(locked || echo '. PA enkriptim: krijoni çelësat')"
}

photos() {
  local n=0 x
  root -d "$DB" -c "select purchase_id || '-' || extract(epoch from created_at)::bigint from purchase_files" >"$D/fotot/.lista" || { note fotot jo 0 "Fotot nuk u lexuan"; return 1; }
  while read -r x; do
    [ -e "$D/fotot/$x" ] || [ -e "$D/fotot/$x.age" ] || {
      root -d "$DB" -c "copy (select purchase_id, business_id, filename, content_type, data, created_at from purchase_files where purchase_id = '${x%-*}') to stdout" | gzip | close "$D/fotot/$x$(ext)" || { note fotot jo 0 "Fotoja $x nuk u ruajt"; return 1; }
      n=$((n + 1))
    }
  done <"$D/fotot/.lista"
  rm -f "$D/fotot/.lista"
  note fotot po "$(du -sk "$D/fotot" | awk '{print $1 * 1024}')" "$n të reja"
}

# Pa këta çelësa historia e veprimeve në një kopje të rikthyer nuk lexohet.
history() {
  local x n
  for x in "$H"/*.celesi; do
    [ -e "$x" ] || return 0
    n=$(basename "$x"); [ -e "$D/historia/$n$(ext)" ] && continue
    mkdir -p "$D/historia"; close "$D/historia/$n$(ext)" <"$x" || return 1
  done
}

base() {
  local b oldest
  b="$D/vazhdimi/baza-$(date -u +%Y%m%d-%H%M%S).tar.gz$(ext)"
  if ! { pg_basebackup -h "$SOCK" -U postgres -D - -Ft -X fetch -c fast -z || touch "$D/.deshtoi"; } | close "$b" || [ -e "$D/.deshtoi" ]; then
    rm -f "$D/.deshtoi" "$b"; note vazhdimi jo 0 "Baza e re nuk u bë"; return 1
  fi
  wal
  if at "$(date '+%F %T')" prove; then note vazhdimi po "$(size "$b")" "Baza e re, e provuar"; else note vazhdimi jo 0 "Baza e re nuk u hap në provë"; return 1; fi
  prune "$D/vazhdimi" '^baza-' $BASES
  # Ndryshimet para bazës më të vjetër nuk duhen më.
  oldest=$(ls -1 "$D/vazhdimi" | grep '^baza-' | sort | head -1)
  find "$D/vazhdimi/wal" -type f ! -newer "$D/vazhdimi/$oldest" -mmin +120 -delete
}

# Ndryshimet që Postgres-i i lë te $W çdo 5 minuta.
wal() {
  local x
  for x in "$W"/*.gz; do
    [ -e "$x" ] || return 0
    close "$D/vazhdimi/wal/$(basename "$x")$(ext)" <"$x" || return 1
    rm -f "$x"
  done
}

offsite() {
  local err
  [ -n "${BACKUP_REMOTE:-}${BACKUP_DISK:-}" ] || return 0
  if ! locked; then [ -n "${1:-}" ] && note jashte jo 0 "Jashtë serverit dërgohen vetëm kopje të enkriptuara. Krijoni çelësat."; return 0; fi
  # --immutable: një kopje e dërguar nuk zëvendësohet, as kur ajo këtu prishet ose mbyllet nga një virus.
  if err=$(rclone copy "$D" "${BACKUP_REMOTE:-$J}" --immutable --include '*.age' 2>&1); then [ -z "${1:-}" ] || note jashte po 0 "Të gjitha kopjet janë edhe jashtë"
  else note jashte jo 0 "$(echo "$err" | tail -1)"; return 1; fi
  # Në depon me qira kopjet e vjetra i fshin rregulli i vetë depos: ky server nuk ka të drejtë fshirjeje.
  if [ -z "${BACKUP_REMOTE:-}" ]; then keep "$J"; fi
}

keep() {
  prune "$1/ditore" '^marketetos-' $DAILY; prune "$1/javore" '^marketetos-' $WEEKLY; prune "$1/mujore" '^marketetos-' $MONTHLY; prune "$1/vazhdimi" '^baza-' $BASES
}

# Ngre një databazë të përkohshme siç ishte në një çast; «prove» vetëm e kontrollon.
at() { # koha prove|dalja
  local t moment b limit x s y target as ok i
  t="${TMPDIR:-/tmp}/ne-kohe.$$"; mkdir -p "$t/wal" "$t/db"
  # Koha shkruhet sipas orës së vendit (TZ); databaza e merr në UTC.
  moment=$(date -d "$1" +%s) || { rm -rf "$t"; echo "Koha shkruhet kështu: 2026-12-22 14:35"; return 1; }
  b="" limit=$(date -u -d "@$moment" +%Y%m%d-%H%M%S)
  for x in $(ls -1 "$D/vazhdimi" | grep '^baza-' | sort); do s=${x#baza-}; [ "$(echo "${s%%.*}" | tr -d -)" -le "$(echo "$limit" | tr -d -)" ] && b=$x; done
  [ -n "$b" ] || { say "Nuk ka bazë para kësaj kohe"; rm -rf "$t"; return 1; }
  open "$D/vazhdimi/$b" | tar xz -C "$t/db"
  for x in "$D/vazhdimi/wal"/*; do [ -e "$x" ] || continue; y=$(basename "$x" .age); open "$x" | gunzip >"$t/wal/${y%.gz}" || true; done
  if [ "$2" = prove ]; then target="recovery_target = 'immediate'"; else target="recovery_target_time = '$(date -u -d "@$moment" '+%F %T')+00'"; fi
  printf "listen_addresses = ''\nunix_socket_directories = '%s'\narchive_mode = off\nrestore_command = 'cp %s/wal/%%f %%p'\n%s\nrecovery_target_action = 'promote'\nshared_buffers = 32MB\nlog_min_messages = fatal\n" "$t" "$t" "$target" >>"$t/db/postgresql.auto.conf"
  touch "$t/db/recovery.signal"
  as=""; if [ "$(id -u)" = 0 ]; then chown -R postgres "$t"; as="su-exec postgres"; command -v su-exec >/dev/null || as="gosu postgres"; fi
  chmod 700 "$t/db"
  ok=1
  if $as pg_ctl -D "$t/db" -s -w -t 600 -l "$t/log" start; then
    i=0; while [ "$(psql -h "$t" -U postgres -At -d postgres -c 'select pg_is_in_recovery()' 2>/dev/null)" != f ] && [ $i -lt 600 ]; do i=$((i + 1)); sleep 1; done
    if [ "$2" = prove ]; then psql -h "$t" -U postgres -At -d "$DB" -c 'select count(*) from sales' >/dev/null && ok=0
    else pg_dump -h "$t" -U postgres -Fc "$DB" | close "$2" && ok=0 && say "$(psql -h "$t" -U postgres -At -d "$DB" -c "select count(*) || ' shitje, e fundit ' || coalesce(max(sold_at)::text, '-') from sales")"; fi
    $as pg_ctl -D "$t/db" -s -m immediate stop || true
  else tail -5 "$t/log" 2>/dev/null; fi
  rm -rf "$t"
  return $ok
}

keys() {
  if locked; then echo "Çelësat ekzistojnë. Për çelësa të rinj fshini fillimisht skedarët te $K, por kopjet e vjetra hapen vetëm me çelësat e vjetër."; exit 1; fi
  age-keygen -o "$K/server.txt" 2>/dev/null || { echo "Çelësat nuk u krijuan."; exit 1; }
  a=$(age-keygen 2>/dev/null) b=$(age-keygen 2>/dev/null)
  { cat "$K/server.txt"; echo "$a"; echo "$b"; } | sed -n 's/^# public key: //p' >"$K/publik.txt.ri" && mv "$K/publik.txt.ri" "$K/publik.txt"
  # Kopjet e hapura mbyllen, që të mos mbetet asnjë e palexueshme vetëm në letër.
  find "$D" -type f ! -name '*.age' ! -name '*.part' ! -name '.*' | while read -r f; do close "$f.age" <"$f" && rm -f "$f"; done
  note celesat po 0 "Kopjet enkriptohen"
  cat <<T

ÇELËSAT E RIKTHIMIT — shfaqen vetëm tani.
Shkruajini ose printojini dhe ruajini në DY vende të ndryshme, larg këtij serveri.
Mjafton njëri prej tyre për t'i hapur kopjet. Pa asnjërin, kur serveri prishet, kopjet nuk hapen më nga askush.

1:  $(echo "$a" | grep '^AGE-SECRET')
2:  $(echo "$b" | grep '^AGE-SECRET')

T
}

restore() {
  local f x n
  f=$1; [ -e "$f" ] || f=$(find "$D" -name "$(basename "$1")" -type f | head -1)
  [ -n "$f" ] && [ -e "$f" ] || { echo "Skedari nuk u gjet. Shihni: kopje lista"; exit 1; }
  # Në një server të ri mungon çelësi i serverit: kërkohet njëri nga çelësat në letër.
  case "$f" in *.age) if ! open "$f" >/dev/null 2>&1; then
    printf 'Shkruani çelësin e rikthimit (AGE-SECRET-KEY-...): '; read -r x; echo "$x" >"$K/rikthimi.txt"
    age -d -i "$K/rikthimi.txt" "$f" >/dev/null 2>&1 || { rm -f "$K/rikthimi.txt"; echo "Ky çelës nuk e hap kopjen."; exit 1; }
    rm -f "$K/server.txt"
  fi ;; esac
  if [ "$(root -d postgres -c "select count(*) from pg_stat_activity where datname = '$DB' and usename = 'marketetos'")" != 0 ]; then echo "Ndaleni fillimisht serverin: docker compose stop app"; exit 1; fi
  # Gjendja e tanishme nuk humbet: ruhet para se të zëvendësohet.
  say "Po ruaj gjendjen e tanishme"; pg_dump -h "$SOCK" -U postgres -Fc "$DB" | close "$D/para-rikthimit-$(date +%Y%m%d-%H%M%S).dump$(ext)"
  prune "$D" '^para-rikthimit-' 3
  root -d postgres -c 'drop database if exists kopje_e_re' -c 'create database kopje_e_re owner marketetos' -c 'revoke connect on database kopje_e_re from public'
  open "$f" | pg_restore -h "$SOCK" -U postgres -d kopje_e_re --exit-on-error
  ls -1 "$D/fotot" 2>/dev/null | sort -t- -k6 -r | while read -r x; do
    { echo 'begin; create temp table t (like purchase_files); copy t (purchase_id, business_id, filename, content_type, data, created_at) from stdin;'; open "$D/fotot/$x" | gunzip; echo '\.'
      echo 'insert into purchase_files (purchase_id, business_id, filename, content_type, data, created_at) select t.purchase_id, t.business_id, t.filename, t.content_type, t.data, t.created_at from t join purchases p on p.id = t.purchase_id on conflict do nothing; commit;'; } | root -d kopje_e_re >/dev/null || say "Fotoja $x nuk u kthye"
  done
  # Çelësat e historisë i shtohen atyre që ka ky server; i lexon përdoruesi i programit.
  for x in "$D/historia"/*; do
    [ -e "$x" ] || continue
    n=$(basename "$x" .age); [ -e "$H/$n" ] && continue
    mkdir -p "$H"; open "$x" >"$H/$n" && touch -d '2000-01-01 00:00' "$H/$n" && chown -R 10001 "$H" 2>/dev/null || say "Çelësi i historisë $n nuk u kthye"
  done
  # Databaza e vjetër zëvendësohet vetëm pasi e reja është e plotë.
  root -d postgres -c "alter database \"$DB\" rename to kopje_e_vjeter" -c "alter database kopje_e_re rename to \"$DB\"" -c 'drop database kopje_e_vjeter'
  say "U kthye: $(sales "$DB") shitje, $(root -d "$DB" -c 'select count(*) from purchase_files') foto. Niseni serverin: docker compose start app"
}

# Çdo pjesë provohet edhe kur një tjetër dështon; në fund dihet nëse të gjitha dolën mirë.
all() {
  local bad=0
  dump || bad=1
  photos || bad=1
  history || bad=1
  [ -n "$(find "$D/vazhdimi" -name 'baza-*' -mtime -7 | head -1)" ] || base || bad=1
  wal || bad=1
  keep "$D"
  offsite nata || bad=1
  return $bad
}

loop() {
  # Kopjet e versioneve të para rrinin drejtpërdrejt te dosja.
  for f in "$D"/marketetos-*.dump; do [ -e "$f" ] && mv "$f" "$D/ditore/"; done
  # Në nisjen e parë tabelat i krijon vetë aplikacioni.
  until sales "$DB" >/dev/null 2>&1; do sleep 5; done
  i=0
  while true; do
    today=$(date +%Y%m%d)
    if [ "$(cat "$D/.nata" 2>/dev/null)" != "$today" ] && { [ "$(date +%H)" -ge 2 ] || [ ! -e "$D/.nata" ]; }; then
      exec 9>/tmp/kopje.radha; flock 9
      if all; then echo "$today" >"$D/.nata"; else say "Kopja dështoi, provohet përsëri pas pak"; exec 9>&-; sleep 600; fi
    fi
    # Rikthimi me dorë dhe puna e vazhdueshme nuk bëhen njëkohësisht.
    exec 9>/tmp/kopje.radha; flock 9
    if wal; then
      if [ $((i % 5)) = 0 ]; then offsite || true; fi
      # Një herë në 15 minuta shënohet se ndryshimet po ruhen.
      if [ $((i % 15)) = 0 ] && [ -n "$(find "$D/vazhdimi/wal" -type f -mmin -15 | head -1)" ]; then note vazhdimi po 0 "Ndryshimet po ruhen"; fi
    else note vazhdimi jo 0 "Ndryshimet nuk u ruajtën"; fi
    exec 9>&-
    i=$((i + 1)); sleep 60
  done
}

case "${1:-}" in celesat | tani | rikthe | ne-kohe) exec 9>/tmp/kopje.radha; flock 9 ;; esac
case "${1:-}" in
  celesat) keys ;;
  tani) all ;;
  lista) cd "$D" && find ditore javore mujore vazhdimi/baza-* para-* ne-kohe-* -type f 2>/dev/null | sort | while read -r f; do printf '%10s  %s\n' "$(size "$f")" "$f"; done ;;
  rikthe) restore "${2:?Shkruani emrin e kopjes}" ;;
  ne-kohe) f="$D/ne-kohe-$(date +%Y%m%d-%H%M%S).dump$(ext)"; wal; at "${2:?Shkruani kohën}" "$f" && echo "Gati. Për ta kthyer: kopje rikthe $(basename "$f")" ;;
  *) loop ;;
esac
