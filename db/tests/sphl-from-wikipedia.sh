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
check "the archive includes every cached file" "$(q "select count(*) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')"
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
  select count(*) || '/' || count(*) filter (where x.external_key='Q1112758')
  from core.external_id x join core.franchise f on x.entity_id=f.franchise_id
  join meta.source src on src.source_id=x.source_id
  where x.entity_kind='franchise' and f.source_key like 'sphl:%' and src.code='wikidata'")" 25/0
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

step 302_sphl_standings_playoffs
check "193 standings across the 22 completed or curtailed seasons" "$(q "
  select count(*) || '/' || count(distinct t.season_id)
  from core.standing st join core.team_season t using(team_season_id) where st.source_key like 'wpsphl:standing:%'")" 193/22
check "2004–05 top standing: Knoxville with 34 wins and 68 points" "$(q "
  select concat_ws('/', i.full_name, st.wins, st.points)
  from core.standing st join core.team_season t using(team_season_id)
  join core.franchise_identity i using(franchise_identity_id) join core.season s using(season_id)
  where s.league_code='sphl' and s.start_year=2004 and st.league_rank=1")" "Knoxville Ice Bears/34/68"
check "125 playoff series with a winner and both game-win totals" "$(q "
  select count(*) || '/' || count(*) filter (where winner_team_season_id is not null
    and higher_seed_wins is not null and lower_seed_wins is not null)
  from core.series where source_key like 'wpsphl:series:%'")" 125/125
final() {
  q "select concat_ws('/', i.full_name, r.higher_seed_wins, r.lower_seed_wins)
     from core.series r join core.season s using(season_id)
     join core.team_season t on t.team_season_id=r.winner_team_season_id
     join core.franchise_identity i using(franchise_identity_id)
     where s.league_code='sphl' and s.start_year=$1 and r.round_label='President''s Cup Final'"
}
check "2005 Cup final: Columbus swept Macon in two games" "$(final 2004)" "Columbus Cottonmouths/2/0"
check "2026 Cup final: Evansville beat Peoria in five games" "$(final 2025)" "Evansville Thunderbolts/3/2"
check "21 President's Cup winners and 21 Coffey Trophy winners" "$(q "
  select count(*) filter (where a.kind='championship') || '/' || count(*) filter (where a.kind='team_award')
  from core.award_winner w join core.award a using(award_id) where a.league_code='sphl'")" 21/21
check "2012–13: Fayetteville won the Coffey Trophy and Pensacola won the Cup" "$(q "
  select string_agg(w.winner_name, '/' order by a.kind desc)
  from core.award_winner w join core.award a using(award_id) join core.season s using(season_id)
  where a.league_code='sphl' and s.start_year=2012")" "Fayetteville FireAntz/Pensacola Ice Flyers"
check "2019–20 has standings but no playoff series or award winner" "$(q "
  select (select count(*) from core.standing st join core.team_season t using (team_season_id) where t.season_id=s.season_id)
         || '/' || (select count(*) from core.series r where r.season_id=s.season_id)
         || '/' || (select count(*) from core.award_winner w where w.season_id=s.season_id)
  from core.season s where s.league_code='sphl' and s.start_year=2019")" 10/0/0
check "2026–27 has no published standings or awards in the source snapshot" "$(q "
  select (select count(*) from core.standing st join core.team_season t using(team_season_id) where t.season_id=s.season_id)
         || '/' || (select count(*) from core.award_winner w where w.season_id=s.season_id)
  from core.season s where s.league_code='sphl' and s.start_year=2026")" 0/0

keys() {
  q "select md5(string_agg(k, ',' order by k)) from (
       select 'c:' || franchise_id || ':' || source_key as k from core.franchise where source_key like 'sphl:%'
       union all select 'i:' || franchise_identity_id || ':' || franchise_id || ':' || valid_during
       from core.franchise_identity
       union all select 't:' || t.team_season_id || ':' || t.franchise_identity_id || ':' || t.home_venue_id
       from core.team_season t join core.season s using(season_id) where s.league_code='sphl'
       union all select 'v:' || venue_id || ':' || source_key from core.venue
       union all select 's:' || series_id || ':' || source_key from core.series where source_key like 'wpsphl:%'
       union all select 'a:' || award_winner_id || ':' || source_key from core.award_winner where source_key like 'wpsphl:%'
     ) x"
}
before="$(keys)"
build_clubs
step 302_sphl_standings_playoffs
check "rerunning the builds preserves IDs" "$(keys)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),
   ('ohl','hockey'),('whl','hockey'),('memorial','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 178_alignment 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded \
  198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "four season notes, including two linked to their clubs" "$(q "
  select count(*) || '/' || count(n.franchise_id)
  from core.season_note n join core.season s using(season_id) where s.league_code='sphl'")" 4/2
check "anon sees the 2026 champion and the 2019–20 title gap" "$(q "
  set role anon;
  select (select champion from api.season_summary where league='sphl' and year=2025)
         || '/' || (select count(*) from api.title_not_awarded where league='sphl' and year=2019)")" "Evansville Thunderbolts/1"
for check_file in db/checks/{040,051,052,053,093}_*.sql; do
  check "$(basename "$check_file") returns no rows on scratch" "$(psql_ < "$check_file")" ""
done
printf '%s SPHL scratch checks passed\n' "$passed"
