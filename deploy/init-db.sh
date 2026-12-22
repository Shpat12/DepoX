#!/bin/sh
# Niset vetëm herën e parë, kur databaza është bosh. Aplikacioni punon me një përdorues pa të drejta administratori:
# nuk mund të krijojë role, të lexojë skedarë të serverit ose t'i prekë databazat e tjera.
set -e
psql -v ON_ERROR_STOP=1 -v pass="$DB_PASSWORD" -d postgres <<'SQL'
create role app_tenant nologin;
create role marketetos login password :'pass';
grant app_tenant to marketetos with admin option;
create database marketetos owner marketetos;
revoke connect on database marketetos from public;
SQL
