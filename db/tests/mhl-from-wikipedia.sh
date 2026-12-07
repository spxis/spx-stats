#!/bin/bash
# Replay archived English Wikipedia data on a disposable Postgres.
# Usage: bash db/tests/mhl-from-wikipedia.sh <archive SQL> <MHL load SQL>
set -euo pipefail

ARCHIVE="${1:?pass archive SQL}"
LEAGUE="${2:?pass MHL load SQL}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME="${SCRATCH_NAME:-spx-scratch-mhl-test}"
PORT="${SCRATCH_PORT:?set SCRATCH_PORT to an assigned scratch port}"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:$PORT" postgres:17-alpine -p "$PORT" >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
ready=0
for _ in $(seq 1 45); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p "$PORT" -U postgres -d spx_stats >/dev/null 2>&1; then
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
docker cp "$ROOT/db/seed" "$NAME:/work/db/"
psql_() { docker exec -i -w /work "$NAME" psql -X -qAt -p "$PORT" -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
step() { psql_ < "$ROOT/db/build/$1.sql" >/dev/null; }
q() { psql_ -c "$1"; }
check() {
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s: got %s, expected %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  printf 'ok   %s\n' "$1"
}
q 'create role anon; create role authenticated; create role ingest_writer; create role service_role;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;' >/dev/null
for file in "$ROOT"/db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
psql_ < "$ARCHIVE"
check 'source records match the archive hashes' "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
psql_ < "$LEAGUE"

# A previously catalogued franchise may be keyed by an item for one of its eras.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key) values ('hockey',(select source_id from meta.source where code='wikidata'),'Q17163986');
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise',franchise_id,source_id,'Q17163986' from core.franchise where source_key='Q17163986';" >/dev/null

step 480_mhl_clubs
step 481_mhl_home_arenas
check '60 league seasons from 1967–68 through 2026–27' "$(q "select count(*) from core.season where league_code='mhl'")" 60
check 'league levels change in 1977–78' "$(q "select string_agg(notes, '/' order by start_year) from core.season where league_code='mhl' and start_year between 1976 and 1977")" 'Junior B/Tier II Junior A'
check 'the two Truro Bearcats franchises remain separate' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Truro Bearcats'")" 2
check 'Woodstock and Grand Falls share the existing Wikidata franchise' "$(q "select string_agg(i.full_name, '/' order by lower(i.valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='Q17163986'")" 'Woodstock Slammers/Grand Falls Rapids'
check 'Truro used Rath Eastlink in 2025–26' "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='mhl' and s.start_year=2025 and f.source_key='mhl:TRURO'")" 'Rath Eastlink Community Centre'

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot)"
step 480_mhl_clubs
step 481_mhl_home_arenas
check 'rerun preserves club seasons, identities and arenas' "$(snapshot)" "$before"
q "select count(distinct t.franchise_id), count(*), count(t.home_venue_id)
   from core.team_season t join core.season s using(season_id) where s.league_code='mhl';"
