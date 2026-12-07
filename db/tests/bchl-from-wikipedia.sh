#!/bin/bash
# Replay the BCHL source cache on a disposable Postgres.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
NAME=spx-scratch-bchl
PORT=7744
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:5432" postgres:17-alpine >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
for _ in $(seq 1 60); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null
docker exec "$NAME" mkdir -p /work/db
docker cp db/seed "$NAME:/work/db"
docker cp db/build "$NAME:/work/db"
psql_() { docker exec -i -w /work "$NAME" psql -X -q -t -A -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
step() { psql_ -f "db/build/$1.sql" >/dev/null; }
q() { psql_ -c "$1"; }
passed=0
check() {
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s: got %s, expected %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  printf 'ok   %s\n' "$1"
  passed=$((passed + 1))
}
psql_ -c "create role anon nologin; create role authenticated nologin; create role ingest_writer nologin; create role service_role nologin;
  create extension btree_gist; create extension pg_trgm; create extension unaccent;" >/dev/null
for file in db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
step 360_bchl_clubs
step 361_bchl_home_arenas
check "BCHL lists 66 seasons from 1961–62 through 2026–27" "$(q "select count(*) from core.season where league_code='bchl'")" 66
check "the four league names have non-overlapping eras" "$(q "select string_agg(short_name, '/' order by lower(valid_during)) from ref.league_name where league_code='bchl'")" OMJHL/OJHL/BCJHL/BCHL
check "the original Chilliwack Chiefs became the Langley Rivermen" "$(q "select string_agg(full_name, '/' order by lower(valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='bchl:RICHMOND'")" 'Richmond Sockeyes/Chilliwack Chiefs/Langley Chiefs/Langley Rivermen'
check "Burnaby and Alberni Valley are one Bulldogs franchise" "$(q "select string_agg(full_name, '/' order by lower(valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='bchl:ALBERNI'")" 'Burnaby Bulldogs/Alberni Valley Bulldogs'
echo "$passed BCHL checks passed"
