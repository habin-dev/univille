#!/bin/bash
# 로컬 Postgres(16)를 임시로 띄워서 스키마 + 시드 + 보안 테스트를 돌린다.
#   bash supabase/tests/run.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)}"
TMP="$(mktemp -d)"
trap '"$PGBIN/pg_ctl" -D "$TMP/data" stop -m fast >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT
RUNAS=""; [ "$(id -u)" = 0 ] && { chown -R postgres "$TMP"; RUNAS="runuser -u postgres --"; }
$RUNAS "$PGBIN/initdb" -D "$TMP/data" -U postgres -A trust >/dev/null
$RUNAS "$PGBIN/pg_ctl" -D "$TMP/data" -o "-k $TMP -p 54329 -c listen_addresses=''" -l "$TMP/log" start >/dev/null
PSQL=(psql -h "$TMP" -p 54329 -U postgres -d postgres -v ON_ERROR_STOP=1 -q)
"${PSQL[@]}" -f "$HERE/supabase_stub.sql"
for m in "$HERE"/../migrations/*.sql; do "${PSQL[@]}" -f "$m"; done
"${PSQL[@]}" -f "$HERE/../seed.sql"
"${PSQL[@]}" -f "$HERE/security_test.sql"
PSQL_CMD="${PSQL[*]}" bash "$HERE/concurrency_test.sh"
echo 'CONCURRENCY TEST PASSED'
