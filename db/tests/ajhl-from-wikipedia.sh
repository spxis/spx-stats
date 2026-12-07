#!/bin/bash
# Replay the AJHL builds in a disposable Postgres. Pass the archive and season load SQL for a full replay.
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
if [ "$#" -gt 0 ]; then
  psql_ < "${1:?pass the archive SQL}"
  check "archived revision metadata and raw pages match their hashes" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
  psql_ < "${2:?pass the AJHL season load SQL}"
  step 382_ajhl_standings_playoffs
  step 178_alignment
  check "all parsed standings are attached to clubs" "$(q "select (select count(*) from legacy_wikipedia_hockey_minor.standing where league='ajhl') - (select count(*) from core.standing where source_key like 'wpajhl:standing:%')")" 0
  check "all parsed series are attached to clubs" "$(q "select (select count(*) from legacy_wikipedia_hockey_minor.series where league='ajhl') - (select count(*) from core.series where source_key like 'wpajhl:series:%')")" 0
  check "1964 Calgary Buffaloes won the inaugural final 3–1" "$(q "select round_label || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpajhl:series:1963:%'")" "AJHL Championship Final/3/1"
  check "2025 Calgary Canucks won the final 4–0" "$(q "select round_label || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpajhl:series:2024:%' and round_number=6")" "Inter Pipeline Cup Final/4/0"
  check "2025 Calgary won the regular-season title on a points tie" "$(q "select winner_name from core.award_winner where source_key like 'wpajhl:regular:2024:%'")" "Calgary Canucks"
  check "2025 Whitecourt won the North with 78 points" "$(q "select d.name || '/' || st.division_rank || '/' || st.points from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpajhl:standing:2024:ajhl:WOLVERINES'")" "North Division/1/78"
  check "No Calgary Cowboys regular standings in 1963–64" "$(q "select count(*) from core.standing where source_key like 'wpajhl:standing:1963:%'")" 0
  check "No standings duplicated from the Maple Leafs redirect" "$(q "select count(*) from core.standing where source_key like 'wpajhl:standing:%:ajhl:MAPLELEAFS'")" 0
  check "all standings reconcile when games played are known" "$(psql_ < db/checks/040_standings_games_played.sql)" ""
  q "select (select count(*) from core.standing where source_key like 'wpajhl:standing:%'),
            (select count(*) from core.series where source_key like 'wpajhl:series:%'),
            (select count(*) from core.award_winner where source_key like 'wpajhl:champion:%'),
            (select count(*) from core.award_winner where source_key like 'wpajhl:regular:%');"
fi
q "select count(distinct s.season_id), count(distinct t.franchise_id), count(t.team_season_id)
   from core.season s left join core.team_season t using(season_id) where s.league_code='ajhl';"
echo "$passed AJHL checks passed"
