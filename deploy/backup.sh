#!/bin/sh
# Kopje rezervë. Shkruhet fillimisht si .part, që një kopje e ndërprerë të mos merret për të plotë.
set -eu
# Kopja përmban gjithë të dhënat e marketeve: e lexon vetëm pronari i skedarit.
umask 077
dir=${BACKUP_DIR:-/backups}
f="$dir/marketetos-$(date +%Y%m%d-%H%M%S).dump"
pg_dump -Fc -f "$f.part"
mv "$f.part" "$f"
ls -1t "$dir"/marketetos-*.dump | tail -n +15 | while read -r old; do rm -f "$old"; done
echo "Backup: $f"
