#!/bin/bash
# Replay the SPHL raw archive and check its published history on scratch Postgres.
# Usage: SCRATCH_PORT=7744 bash db/tests/sphl-from-wikipedia.sh RAW_DIR ARCHIVE_SQL
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="$(cd "$(dirname "${2:?pass the archive SQL}")" && pwd)/$(basename "$2")"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-sphl-test}"
PORT="${SCRATCH_PORT:?name a free scratch port}"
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

q "create role anon nologin; create role authenticated nologin; create role ingest_writer nologin; create role service_role nologin;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;" >/dev/null
for file in db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac # production only / needs populated stat reference
  psql_ -1 < "$file" > /dev/null
done
psql_ < "$ARCHIVE"
check "archived source bytes match their SHA-256" "$(q "select bool_and(sha256 = encode(sha256(data), 'hex')) from legacy_files.raw_archive")" t
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py sphl --no-archive >/dev/null

build_clubs() {
  step 300_sphl_clubs
  step 301_sphl_home_arenas
}
build_clubs
check "23 seasons, 23 franchises, 205 team seasons, 205 home arenas" "$(q "
  select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) || '/' ||
         count(t.team_season_id) || '/' || count(t.home_venue_id)
  from core.season s join core.team_season t using(season_id) where s.league_code='sphl'")" 23/23/205/205
check "25 Wikidata club IDs, without the item that combines multiple Columbus franchises" "$(q "
  select count(*) from core.external_id x join core.franchise f on x.entity_id=f.franchise_id
  where x.entity_kind='franchise' and f.source_key like 'sphl:%' and x.external_key <> 'Q1112758'")" 25
check "Augusta and Macon share a franchise, with no team seasons during the hiatus" "$(q "
  select string_agg(s.start_year::text, ',' order by s.start_year)
  from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id)
  where s.league_code='sphl' and f.source_key='sphl:augusta-macon'")" 2010,2011,2012,2015,2016,2017,2018,2019,2020,2021,2022,2023,2024,2025,2026
check "Jacksonville played at Jacksonville Ice in 2007–08" "$(q "
  select v.source_key from core.team_season t join core.season s using(season_id)
  join core.venue v on v.venue_id=t.home_venue_id join core.franchise f using(franchise_id)
  where s.league_code='sphl' and s.start_year=2007 and f.source_key='sphl:jacksonville'")" Q6117983
check "Pee Dee's 2026–27 club is distinct from the Cyclones" "$(q "
  select count(distinct franchise_id) from core.franchise_identity where full_name in ('Pee Dee Cyclones','Pee Dee IceCats')")" 2

keys() {
  q "select md5(string_agg(k, ',' order by k)) from (
       select 'c:' || franchise_id || ':' || source_key as k from core.franchise where source_key like 'sphl:%'
       union all select 'i:' || franchise_identity_id || ':' || franchise_id || ':' || valid_during
       from core.franchise_identity
       union all select 't:' || t.team_season_id || ':' || t.franchise_identity_id || ':' || t.home_venue_id
       from core.team_season t join core.season s using(season_id) where s.league_code='sphl'
       union all select 'v:' || venue_id || ':' || source_key from core.venue
     ) x"
}
before="$(keys)"
build_clubs
check "rerunning club and arena builds preserves IDs" "$(keys)" "$before"
printf '%s SPHL scratch checks passed\n' "$passed"
