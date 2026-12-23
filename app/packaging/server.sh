#!/usr/bin/env bash
# Nis një server demo të freskët për provat e aplikacionit: server.sh rruga/marketetos.jar [porta]  (PostgreSQL duhet të jetë i ndezur)
set -euo pipefail
export PGHOST=${PGHOST:-localhost}
port=${2:-8080} log=server-${2:-8080}.log
psql -d postgres -tAc "select 1 from pg_roles where rolname = 'marketetos'" | grep -q 1 || psql -d postgres -qc "create role marketetos login createrole password 'marketetos'"
psql -d postgres -qc "create database demo_$port owner marketetos"
# NEW=1: server i ri pa Super Admin, me kod instalimi.
# Kuponët fiskalë të provës mbeten në radhë: asgjë nuk dërgohet te ATK-ja.
export DB_URL=jdbc:postgresql://$PGHOST:5432/demo_$port PORT=$port FISCAL_TEST_URL=http://127.0.0.1:9 FISCAL_LIVE_URL=http://127.0.0.1:9
[ -n "${NEW:-}" ] || export APP_DEMO=true DEMO_PASSWORD=demo1234 ADMIN_PASSWORD=prove-1234
nohup java -Xmx512m -jar "$1" > "$log" 2>&1 &
for _ in $(seq 60); do grep -q "marketi demo\|kod instalimi" "$log" && curl -sf "localhost:$port/api/info" && exit 0; sleep 1; done
cat "$log"; exit 1
