#!/bin/bash
# Replay the USHL source cache on a disposable Postgres.
# Usage: bash db/tests/ushl-from-wikipedia.sh <raw cache> <archive SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="$(cd "$(dirname "${2:?pass the SQL produced by scripts/archive_raw.py}")" && pwd)/$(basename "$2")"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-ushl-test}"
PORT="${SCRATCH_PORT:-7748}"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:5432" postgres:17-alpine >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
ready=0
for _ in $(seq 1 60); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [ "$ready" = 0 ]; then
  docker logs --tail 25 "$NAME" >&2
  exit 1
fi
docker exec "$NAME" mkdir -p /work/db
docker cp db/seed "$NAME:/work/db/"
docker cp db/build "$NAME:/work/db/"
export HOCKEY_MINOR_PSQL="docker exec -i -w /work $NAME psql -X -q -U postgres -d spx_stats -v ON_ERROR_STOP=1"
export HOCKEY_MINOR_CACHE="$RAW" HOCKEY_MINOR_OFFLINE=1 PYTHONDONTWRITEBYTECODE=1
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
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac # production only / depends on populated stat reference
  if ! psql_ -1 < "$file" > /dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
psql_ < "$ARCHIVE"
check "archive files match stored SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"

# The previous IHL and AHL builds already own these two franchises.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikipedia','Wikipedia','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key)
     select 'hockey',source_id,x from meta.source cross join unnest(array['ahl:MILADMIRALS','ihl:DESMOINES']) x where code='wikipedia';" >/dev/null
python3 -I scripts/hockey_minor/season.py ushl --no-archive >/dev/null
clubs() {
  step 280_ushl_clubs
  step 281_ushl_home_arenas
}
clubs
check "65 seasons, 47 franchise histories and 700 club seasons" "$(q "select count(distinct season_id)||'/'||count(distinct franchise_id)||'/'||count(team_season_id) from core.team_season join core.season using(season_id) where league_code='ushl'")" 65/47/700
check "553 club seasons with dated home arenas" "$(q "select count(*) from core.team_season join core.season using(season_id) where league_code='ushl' and home_venue_id is not null")" 553
check "1980 Waterloo split and name continuity" "$(q "select string_agg(f.source_key||'='||i.full_name,'/' order by f.source_key,s.start_year) from core.team_season t join core.franchise f using(franchise_id) join core.franchise_identity i using(franchise_identity_id) join core.season s using(season_id) where s.league_code='ushl' and s.start_year between 1979 and 1980 and f.source_key in ('ushl:WATERLOO1','ushl:WATERLOO2')")" "ushl:WATERLOO1=Waterloo Black Hawks/ushl:WATERLOO1=Dubuque Fighting Saints/ushl:WATERLOO2=Hennepin Nordiques/ushl:WATERLOO2=Waterloo Black Hawks"
check "reuses the AHL Milwaukee and IHL Des Moines franchises" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='ushl' and f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')")" 6
check "35 dated club items, with the shared Waterloo item excluded" "$(q "select count(*) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id where x.entity_kind='franchise' and (f.source_key like 'ushl:%' or f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')) and x.external_key<>'Q426189'")" 35
check "the Chicago Steel used Fox Valley through 2025–26" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='ushl' and s.start_year=2025 and f.source_key='ushl:CHICAGO'")" "Fox Valley Ice Arena"

ids() {
  q "select md5(string_agg(to_jsonb(t)::text, ',' order by team_season_id)) from core.team_season t join core.season s using(season_id) where s.league_code='ushl'"
}
before="$(ids)"
clubs
check "club and venue links retain their IDs on rerun" "$(ids)" "$before"
printf '%s USHL scratch checks passed\n' "$passed"
