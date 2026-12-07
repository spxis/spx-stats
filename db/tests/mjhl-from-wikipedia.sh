#!/bin/bash
# Replay archived English Wikipedia data on a disposable Postgres.
# Usage: bash db/tests/mjhl-from-wikipedia.sh <archive SQL> <MJHL load SQL> [<Centennial Cup load SQL>]
set -euo pipefail

ARCHIVE="${1:?pass archive SQL}"
LEAGUE="${2:?pass MJHL load SQL}"
NATIONAL="${3:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME=spx-scratch-mjhl-test
PORT=7748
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

# An existing hockey franchise identified by Wikidata even under a different source key.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key) values ('hockey',(select source_id from meta.source where code='wikidata'),'Q898206');
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise',franchise_id,source_id,'Q898206' from core.franchise where source_key='Q898206';" >/dev/null

step 420_mjhl_clubs
step 421_mjhl_home_arenas
check '110 seasons, including the published 1918 final and the 2026–27 listing' "$(q "select count(*) from core.season where league_code='mjhl'")" 110
check 'Brandon Wheat Kings kept their existing franchise' "$(q "select count(*) from core.team_season t join core.franchise f using(franchise_id) join core.season s using(season_id) where s.league_code='mjhl' and s.start_year=1966 and f.source_key='Q898206'")" 1
check '1967–68 Selkirk is a provincial entrant only' "$(q "select count(*) from core.franchise_league m join core.franchise f using(franchise_id) where m.league_code='mjhl' and m.valid_during @> date '1967-11-15' and f.source_key='mjhl:SELKIRK'")" 0
check 'Winnipeg Saints and Virden Oil Capitals share one franchise' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name in ('Winnipeg Saints','Virden Oil Capitals')")" 1
check 'the 2025–26 Pistons have Southeast Event Centre' "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='mjhl' and s.start_year=2025 and f.source_key='mjhl:PISTONS'")" 'Southeast Event Centre'
check 'two Portage Terriers clubs preserve distinct franchises' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Portage Terriers'")" 2
check 'the pre-2025 Winnipeg Monarchs and the renamed Freeze were separate' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Winnipeg Monarchs'")" 3

step 422_mjhl_standings_playoffs
step 178_alignment
q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values
   ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('ohl','hockey'),('whl','hockey'),
   ('memorial','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
step 196_title_not_awarded
check 'both interrupted seasons have no Turnbull Cup winner' "$(q "select count(*) from core.title_not_awarded where league_code='mjhl'")" 2
check 'Brandon won 26 and scored 231 in the 1950–51 table' "$(q "select wins || '/' || points_for from core.standing where source_key='wpmjhl:standing:1950:whl:BRANDON'")" 26/231
check '2007–08 Selkirk won the regular season and was in the Addison Division' "$(q "select w.winner_name || '/' || d.name from core.award_winner w join core.team_season t using(team_season_id) join core.division d using(division_id) where w.source_key='wpmjhl:regular:2007:mjhl:SELKIRK'")" 'Selkirk Steelers/Addison Division'
check 'the 1972–73 points series retains its basis and no invented game-win totals' "$(q "select count(*) from core.series where source_key like 'wpmjhl:series:1972:%' and round_label like '%(points 9–7)' and higher_seed_wins is null and lower_seed_wins is null")" 1
check 'three of four 2020 matchups were unfinished' "$(q "select count(*) from core.series where source_key like 'wpmjhl:series:2019:%' and winner_team_season_id is null")" 3
check '2026 Turnbull Cup: Niverville swept Virden' "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key='wpmjhl:series:2025:mjhl:NIVERVILLE:mjhl:VIRDEN' and round_label='Turnbull Cup Final'")" 4/0
check 'data check 040' "$(psql_ < "$ROOT"/db/checks/040_*.sql)" ''
