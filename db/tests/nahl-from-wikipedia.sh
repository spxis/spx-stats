#!/bin/bash
# Replay the archived NAHL source on disposable Postgres.
# Usage: bash db/tests/nahl-from-wikipedia.sh <raw cache> <archive SQL>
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

# The USHL hand-off may already hold the franchise that played in Boardman.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('ushl','hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikipedia','Wikipedia','website'),('wikidata','Wikidata','website') on conflict do nothing;
   with f as (insert into core.franchise(sport_code,source_id,source_key)
    select 'hockey', source_id, 'ushl:PHANTOMS' from meta.source where code='wikipedia' returning franchise_id)
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise', f.franchise_id, s.source_id, 'Q3378093' from f cross join meta.source s where s.code='wikidata';
   insert into core.franchise_league(franchise_id,league_code,valid_during,source_id)
   select franchise_id, 'ushl', daterange('2009-07-01', null), source_id from core.franchise where source_key='ushl:PHANTOMS';" >/dev/null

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
check "the NAHL Phantoms reuse the USHL franchise and receive their own arena" "$(q "select f.source_key || '/' || v.name
  from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id)
  join core.venue_name v on v.venue_id=t.home_venue_id where s.league_code='nahl' and s.start_year=2003 and f.source_key='ushl:PHANTOMS'")" "ushl:PHANTOMS/Boardman Ice Zone"
snapshot_clubs() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot_clubs)"
clubs >/dev/null
check "club and arena reruns preserve every row and ID" "$(snapshot_clubs)" "$before"

check "NAHL club and arena counts" "$(q "select count(distinct t.franchise_id) || '/' || count(*) || '/' || count(t.home_venue_id)
  from core.team_season t join core.season s using (season_id) where s.league_code='nahl'")" 81/794/630
check "AFHL/AWHL club and arena counts" "$(q "select count(distinct t.franchise_id) || '/' || count(*) || '/' || count(t.home_venue_id)
  from core.team_season t join core.season s using (season_id) where s.league_code='awhl'")" 19/77/42
check "93 vetted franchise Wikidata links" "$(q "select count(*) from core.external_id x join meta.source s using (source_id)
  where s.code='wikidata' and x.entity_kind='franchise'")" 93

step 322_nahl_standings_playoffs
step 178_alignment >/dev/null
check "758 published standings, 452 playoff matchups and 52 source revisions" "$(q "select
  (select count(*) from core.standing where source_key like 'wpnahl:standing:%') || '/' ||
  (select count(*) from core.series where source_key like 'wpnahl:series:%') || '/' ||
  (select count(*) from core.external_id where entity_kind='season' and external_key like 'enwiki:%')")" 758/452/52
check "division and record for the 2003–04 Texas Tornado" "$(q "select d.name || '/' || st.games_played || '/' || st.points
  from core.standing st join core.team_season t using (team_season_id) join core.division d using (division_id)
  where st.source_key='wpnahl:standing:2003:nahl:BRAHMAS'")" "South Division/56/98"
check "Springfield won the 1997–98 regular season and Detroit won the Cup" "$(q "select string_agg(w.winner_name, '/' order by a.code)
  from core.award_winner w join core.award a using (award_id) join core.season s using (season_id)
  where s.league_code='nahl' and s.start_year=1997")" "Springfield Jr. Blues/Detroit Compuware Ambassadors"
check "2002–03 Pittsburgh took the regular season and the Cup, 3–1" "$(q "select
  (select string_agg(w.winner_name, '/' order by a.code) from core.award_winner w join core.award a using (award_id) join core.season s using (season_id)
   where s.league_code='nahl' and s.start_year=2002) || '/' ||
  (select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpnahl:series:2002:Robertson Cup Final:%')")" "Pittsburgh Forge/Pittsburgh Forge/3/1"
check "2003–04 Texas took the Cup in one game" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series
  where source_key like 'wpnahl:series:2003:Robertson Cup Final:%'")" 1/0
check "the 2026 champions won the final and had the most points" "$(q "select i.full_name || '/' || r.higher_seed_wins || '/' || st.points
  from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id
  join core.franchise_identity i using (franchise_identity_id)
  join core.standing st using (team_season_id) where r.source_key like 'wpnahl:series:2025:Robertson Cup Final:%'")" "Maryland Black Bears/1/102"
check "2026–27 roster assigns the five Mountain teams without standings" "$(q "select count(*) || '/' || count(st.team_season_id)
  from core.team_season t join core.season s using (season_id) join core.division d using (division_id) left join core.standing st using (team_season_id)
  where s.league_code='nahl' and s.start_year=2026 and d.name='Mountain Division'")" 5/0
check "the archive leaves early series open and retains both published titles" "$(q "select
  (select count(*) from core.series r join core.season s using (season_id) where s.league_code='nahl' and s.start_year < 1995) || '/' ||
  (select count(*) from core.award_winner where source_key like 'wpnahl:champion:cup:%') || '/' ||
  (select count(*) from core.award_winner where source_key like 'wpnahl:champion:regular:%')")" 0/50/51
check "round-robin ties carry no winner" "$(q "select count(*) from core.series
  where source_key like 'wpnahl:series:%Round Robin%' and higher_seed_wins = lower_seed_wins and winner_team_season_id is not null")" 0
snapshot_results() {
  q "select md5(string_agg(t::text, ',' order by t.series_id)) from core.series t;
     select md5(string_agg(t::text, ',' order by t.team_season_id, t.phase, t.as_of, t.source_id)) from core.standing t;
     select md5(string_agg(t::text, ',' order by t.award_winner_id)) from core.award_winner t;"
}
before="$(snapshot_results)"
step 322_nahl_standings_playoffs >/dev/null
check "competition rerun preserves standings, series and winner rows and IDs" "$(snapshot_results)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),
     ('mlb','baseball'),('cfl','football'),('ohl','hockey'),('whl','hockey'),('memorial','hockey') on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded \
  198_home_venue 199_game_venue 209_venue_game_summary; do
  step "$build" >/dev/null
done
q "select api.refresh()" >/dev/null
for id in 040 051 052 053 093; do
  check "data check $id" "$(psql_ < db/checks/"$id"_*.sql)" ""
done
check "anon sees the 2026 Robertson Cup champion" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='nahl'")" "Maryland Black Bears"
check "anon sees the cancelled 2020 Robertson Cup" "$(q "set role anon; select award from api.title_not_awarded where league='nahl' and year=2019")" "Robertson Cup"
echo "$passed NAHL checks passed"
