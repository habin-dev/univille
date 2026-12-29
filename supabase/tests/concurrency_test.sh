#!/bin/bash
# 같은 사용자가 동시에 40번 요청해도 하루 상한(댓글 벽돌 10번)을 넘지 않는지 확인한다.
# run.sh가 PSQL_CMD(psql 접속 명령)를 넘겨 부른다. CONTROL=1이면 잠금을 뺀 함수도 돌려 비교한다.
set -euo pipefail
read -ra PSQL <<<"$PSQL_CMD"
"${PSQL[@]}" -o /dev/null -c "
  insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000c1'), ('00000000-0000-0000-0000-0000000000c2');
  select app.complete_verification(u::uuid, 'sungkyul', extensions_digest.d, (select min(id) from app.colleges where school_id = 'sungkyul'), 'conc' || right(u, 2))
  from unnest(array['00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000c2']) u,
       lateral (select sha256(u::bytea) d) extensions_digest;"
hammer() { # $1 = 함수, $2 = 사용자
  local f; f="$(mktemp)"; # 모두 접속한 뒤 같은 순간에 출발하고, 커밋을 잠깐 늦춰 트랜잭션이 서로 겹치게 한다
  local at; at="$("${PSQL[@]}" -At -c "select clock_timestamp() + interval '1.5 seconds'")"
  echo "select pg_sleep(greatest(0, extract(epoch from '$at'::timestamptz - clock_timestamp())));
        begin; select $1('$2', 'comment', null, 'test', 1); select pg_sleep(0.03); commit;" >"$f"; chmod 644 "$f"
  for _ in $(seq 40); do "${PSQL[@]}" -o /dev/null -f "$f" & done; wait; rm -f "$f"
  "${PSQL[@]}" -At -c "select count(*) from app.bricks where user_id = '$2'"
}
if [ "${CONTROL:-}" = 1 ]; then
  "${PSQL[@]}" -o /dev/null -c "do \$do\$ begin execute regexp_replace(replace(pg_get_functiondef('app.award_bricks'::regproc), 'app.award_bricks', 'app.award_bricks_nolock'), 'perform pg_advisory_xact_lock[^;]*;', ''); end \$do\$;"
  echo "비교: 잠금 없음 → 동시 40건 중 $(hammer app.award_bricks_nolock 00000000-0000-0000-0000-0000000000c2)건 지급 (상한 10)"
fi
n="$(hammer app.award_bricks 00000000-0000-0000-0000-0000000000c1)"
[ "$n" = 10 ] || { echo "FAIL: 동시 요청 40건에서 ${n}건 지급 (상한 10)"; exit 1; }
echo "ok - 동시 요청 40건 중 정확히 10건만 벽돌 지급"
