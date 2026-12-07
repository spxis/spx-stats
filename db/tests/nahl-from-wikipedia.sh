#!/bin/bash
# Replay the archived NAHL source on disposable Postgres.
# Usage: bash db/tests/nahl-from-wikipedia.sh <raw cache> <archive SQL> [clubs]
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-nahl-test}"
PORT="${SCRATCH_PORT:-7744}"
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
step() { psql_ -f "db/build/$1.sql"; }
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
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac # production only / depends on populated stat reference
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
psql_ < "$ARCHIVE"
check "archived files match their stored SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
check "archive has every cached file" "$(q "select count(*) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')"
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py nahl --no-archive >/dev/null

clubs() {
  step 320_nahl_clubs
  step 321_nahl_home_arenas
}
clubs
check "52 NAHL seasons and 10 AFHL/AWHL seasons" "$(q "select count(*) filter (where league_code='nahl') || '/' || count(*) filter (where league_code='awhl') from core.season")" 52/10
check "the NAHL league name changes twice" "$(q "select string_agg(short_name, '/' order by lower(valid_during)) from ref.league_name where league_code='nahl'")" GLJHL/NAJHL/NAHL
check "eight clubs carry the same franchise into the 2003 merger" "$(q "select count(*) from core.team_season a join core.season s on a.season_id=s.season_id
  join core.team_season b on b.franchise_id=a.franchise_id join core.season t on b.season_id=t.season_id
  where (s.league_code, s.start_year, t.league_code, t.start_year)=('awhl', 2002, 'nahl', 2003)")" 8
check "the Bobcats' arena is continuous across the merger" "$(q "select count(distinct t.home_venue_id) || '/' || count(t.home_venue_id)
  from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id)
  where f.source_key='nahl:BISMARCK' and s.start_year in (2002, 2003)")" 1/2
check "Bozeman played at Valley Ice Garden after the merger" "$(q "select n.name from core.team_season t join core.season s using (season_id)
  join core.franchise f using (franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id
  where f.source_key='nahl:BOZEMAN' and s.start_year=2003")" "Valley Ice Garden"
check "same name, two Cleveland lineages and two Wenatchee lineages" "$(q "select count(distinct franchise_id) from core.franchise_identity
  where full_name in ('Cleveland Jr. Barons', 'Wenatchee Wild')")" 4
check "the shared Wenatchee item is left open" "$(q "select count(*) from core.external_id where external_key='Q7982294'")" 0
check "announced Kansas City era has no club season" "$(q "select count(*) from core.franchise_identity i left join core.team_season t using (franchise_identity_id)
  where i.full_name='Kansas City Scouts' and t.team_season_id is null")" 1
check "2026–27 has 36 active clubs" "$(q "select count(*) from core.team_season t join core.season s using (season_id)
  where s.league_code='nahl' and s.start_year=2026")" 36
snapshot_clubs() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot_clubs)"
clubs >/dev/null
check "club and arena reruns preserve every row and ID" "$(snapshot_clubs)" "$before"
echo "$passed NAHL club checks passed"
