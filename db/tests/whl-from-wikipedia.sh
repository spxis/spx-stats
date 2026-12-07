#!/bin/bash
# Replay the archived WHL source and test the league and its Memorial Cup entrants on a disposable Postgres.
# Usage: bash db/tests/ohl-from-wikipedia.sh <combined raw cache> <archive SQL> <Ontario baseline load SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
BASELINE="${3:?pass the Ontario load SQL}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-whl-test}"
PORT="${SCRATCH_PORT:-7745}"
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
check "all archived files match their stored SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
check "WHL archive contains 194 source and metadata files" "$(q "select count(*) from legacy_files.raw_archive")" 194
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"

# Start from the already loaded Ontario hand-off, with Cup-only franchises.
psql_ < "$BASELINE"
for build in 247_ohl_clubs 248_ohl_home_arenas 249_ohl_standings_playoffs 250_memorial_cup; do
  step "$build"
done
q "create schema replay;
   create table replay.cup_teams as select t.team_season_id from core.team_season t join core.season s using(season_id) where s.league_code='memorial';
   create table replay.cup_series as select series_id,source_key from core.series where source_key like 'wpmemorial:series:%';" >/dev/null
check "Ontario baseline has 466 Memorial Cup matchups" "$(q "select count(*) from replay.cup_series")" 466

python3 -I scripts/hockey_minor/season.py whl --no-archive >/dev/null
python3 -I scripts/hockey_minor/season.py memorial --with-whl --no-archive $(seq 1967 2026) >/dev/null
loads() {
  for build in 251_whl_clubs 252_whl_home_arenas 253_whl_standings_playoffs 250_memorial_cup; do
    step "$build"
  done
}
loads
step 178_alignment
q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('sphl','hockey'),('nahl','hockey'),('fphl','hockey'),('sjhl','hockey'),('mjhl','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
step 196_title_not_awarded
check "61 seasons, 26 franchises and 1,035 club seasons" "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) || '/' || count(t.team_season_id) from core.season s left join core.team_season t using(season_id) where s.league_code='whl'")" 61/26/1035
check "1,001 club seasons have a home arena" "$(q "select count(*) from core.team_season join core.season using(season_id) where league_code='whl' and home_venue_id is not null")" 1001
check "43 club Wikidata IDs" "$(q "select count(*) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id join meta.source s on s.source_id=x.source_id where x.entity_kind='franchise' and f.source_key like 'whl:%' and s.code='wikidata'")" 43
check "items shared by separate franchise histories are unassigned" "$(q "select count(*) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id where x.entity_kind='franchise' and f.source_key like 'whl:%' and x.external_key in ('Q1285869','Q1982998','Q1369987','Q1428764')")" 0
check "943 Canadian Hockey League affiliations" "$(q "select count(*) from core.team_season_affiliation a join core.team_season t using(team_season_id) join core.season s using(season_id) where s.league_code='whl' and a.parent_league_code='chl'")" 943
check "three distinct WHL Edmonton Oil Kings lineages" "$(q "select count(distinct franchise_id) from core.franchise_identity join core.franchise using(franchise_id) where full_name='Edmonton Oil Kings' and source_key like 'whl:%'")" 3
check "Calgary Buffaloes and Tri-City Americans share a franchise" "$(q "select string_agg(i.full_name, '/' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='whl' and s.start_year in (1966,1988) and f.source_key='whl:TRICITY'")" "Calgary Buffaloes/Tri-City Americans"
check "1967 founders use CMJHL and the next season uses WCJHL" "$(q "select string_agg(short_name, '/' order by lower(valid_during)) from ref.league_name where league_code='whl'")" CMJHL/WCJHL/WCHL/WHL
check "1,035 standings, 664 series and 58 champions" "$(q "select (select count(*) from core.standing where source_key like 'wpwhl:standing:%') || '/' || (select count(*) from core.series where source_key like 'wpwhl:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpwhl:champion:%')")" 1035/664/58
check "2026–27 standings are a dated snapshot" "$(q "select count(*) || '/' || min(as_of) || '/' || bool_or(is_final) from core.standing where source_key like 'wpwhl:standing:2026:%'")" 23/2026-11-29/false
check "both conference and division rankings are retained in 2007–08" "$(q "select st.conference_rank || '/' || st.division_rank || '/' || d.name from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpwhl:standing:2007:whl:REGINA'")" "2/1/East Division"
check "2021–22 Winnipeg Ice have 68 games and 111 points" "$(q "select games_played || '/' || points from core.standing where source_key='wpwhl:standing:2021:whl:WENATCHEE'")" "68/111"
check "two pandemic seasons had a regular season and no Cup" "$(q "select count(*) from core.title_not_awarded where league_code='whl' and start_year in (2019,2020)")" 2
check "1967 President's Cup, Moose Jaw Canucks 4–1" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpwhl:series:1966:%Cup Final:whl:CANUCKS:whl:REGINA'")" 4/1
check "1989 Swift Current won three playoff series without losing a game" "$(q "select count(*) || '/' || sum(r.higher_seed_wins) || '/' || sum(r.lower_seed_wins) from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise f using(franchise_id) where r.source_key like 'wpwhl:series:1988:%' and f.source_key='whl:SWIFTCURRENT'")" 3/12/0
check "2026 Ed Chynoweth Cup, Everett 4–1" "$(q "select i.full_name || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where r.source_key like 'wpwhl:series:2025:Ed Chynoweth Cup Final:%'")" "Everett Silvertips/4/1"
check "93 Cup editions, 318 entrants, 470 matchups and 91 champions" "$(q "select (select count(*) from core.season where league_code='memorial') || '/' || (select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='memorial') || '/' || (select count(*) from core.series where source_key like 'wpmemorial:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpmemorial:champion:%')")" 93/318/470/91
check "71 WHL entrants use their league franchise" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='memorial' and f.source_key like 'whl:%'")" 71
check "1968 Estevan beat Penticton four games to none in the western playdowns" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpmemorial:series:1967:%:wpmemorial:club:estevan bruins:wpmemorial:club:penticton vees (junior a)'")" 4/0
check "1989 Memorial Cup, Swift Current beat Saskatoon in a single-game final" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpmemorial:series:1988:Final:%saskatoon blades:%swift current broncos'")" 1/0
check "all original tournament teams retain IDs" "$(q "select count(*) from replay.cup_teams o where not exists (select from core.team_season t where t.team_season_id=o.team_season_id)")" 0
check "all original tournament matchups retain IDs and keys" "$(q "select count(*) from replay.cup_series o where not exists (select from core.series r where (r.series_id,r.source_key)=(o.series_id,o.source_key))")" 0

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot)"
loads
check "rerun preserves team seasons, identities, venues, series and awards" "$(snapshot)" "$before"
for id in 040 051 052 093; do
  check "data check $id" "$(psql_ < db/checks/"$id"_*.sql)" ""
done
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index \
  198_home_venue 199_game_venue 209_venue_game_summary; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "season summary agrees with the build" "$(psql_ < db/checks/053_season_summary_current.sql)" ""
check "anon sees the 2026 champion" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='whl'")" "Everett Silvertips"
check "anon sees both title gaps" "$(q "set role anon; select count(*) from api.title_not_awarded where league='whl'")" 2
echo "$passed WHL checks passed"
