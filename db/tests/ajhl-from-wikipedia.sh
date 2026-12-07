#!/bin/bash
# Replay the AJHL builds in a disposable Postgres.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-ajhl-test}"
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
  case "$file" in */131_*|*/149_*|*/197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done

# A club that arrives from an already loaded BCHL branch retains its franchise ID.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_key) values ('hockey','bchl:Bandits');
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise', franchise_id, meta.source.source_id, 'Q4974975' from core.franchise cross join meta.source
   where core.franchise.source_key='bchl:Bandits' and meta.source.code='wikidata';" >/dev/null

step 380_ajhl_clubs
step 381_ajhl_home_arenas
check "1963–64 has five charter clubs" "$(q "select count(*) from core.team_season join core.season using (season_id) where league_code='ajhl' and start_year=1963")" 5
check "original and renamed Calgary Cowboys were different clubs" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Calgary Cowboys'")" 2
check "Brooks reuses the BCHL franchise" "$(q "select count(*) from core.team_season join core.franchise using (franchise_id) where source_key='bchl:Bandits'")" 24
check "Brooks left on February 1, 2024" "$(q "select upper(valid_during) from core.franchise_league join core.franchise f using(franchise_id) where league_code='ajhl' and f.source_key='bchl:Bandits'")" 2024-02-01
check "AJHL clubs remained in the CJHL in 2024–25" "$(q "select count(*) from core.team_season_affiliation join core.team_season using(team_season_id) join core.season using(season_id) where league_code='ajhl' and start_year=2024 and parent_league_code='cjhl'")" 12
check "Calgary played at Henry Viney during the 2021–22 renovations" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.venue_name n on n.venue_id=t.home_venue_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='ajhl' and s.start_year=2021 and i.full_name='Calgary Canucks'")" "Henry Viney Arena"
check "Lloydminster moved to the Cenovus Energy Hub for 2025–26" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.venue_name n on n.venue_id=t.home_venue_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='ajhl' and s.start_year=2025 and i.full_name='Lloydminster Bobcats'")" "Cenovus Energy Hub"
check "up-to-date identity map" "$(psql_ < db/checks/093_row_id_drift.sql)" ""
q "select count(distinct s.season_id), count(distinct t.franchise_id), count(t.team_season_id)
   from core.season s left join core.team_season t using(season_id) where s.league_code='ajhl';"
echo "$passed AJHL checks passed"
