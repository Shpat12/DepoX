#!/usr/bin/env bash
# Nis serverin demo për provat e aplikacionit: server.sh rruga/marketetos.jar  (PostgreSQL duhet të jetë i ndezur)
set -euo pipefail
export PGHOST=${PGHOST:-localhost}
psql -d postgres -qc "create role marketetos login createrole password 'marketetos'" -c "create database marketetos owner marketetos"
APP_DEMO=true ADMIN_PASSWORD=prove-1234 nohup java -Xmx512m -jar "$1" > server.log 2>&1 &
for _ in $(seq 60); do grep -q "marketi demo" server.log && curl -sf localhost:8080/api/info && exit 0; sleep 1; done
cat server.log; exit 1
