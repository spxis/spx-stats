#!/bin/bash
# Replay the BCHL source cache on a disposable Postgres.
# Usage: bash db/tests/bchl-from-wikipedia.sh <raw cache> <archive SQL> <Memorial cache> <WHL load SQL>
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-bchl}"
PORT="${SCRATCH_PORT:-7744}"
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
docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null
docker exec "$NAME" mkdir -p /work/db
docker cp db/seed "$NAME:/work/db"
docker cp db/build "$NAME:/work/db"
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
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
RAW="$(cd "${1:?pass the BCHL source cache}" && pwd)"
ARCHIVE="${2:?pass the BCHL raw archive SQL}"
MEMORIAL="$(cd "${3:?pass the combined 1968–69 Memorial Cup source cache}" && pwd)"
WHL="${4:?pass the previous WHL load SQL}"
export HOCKEY_MINOR_OFFLINE=1
export HOCKEY_MINOR_CACHE="$RAW"
export HOCKEY_MINOR_PSQL="docker exec -i -w /work $NAME psql -X -q -U postgres -d spx_stats -v ON_ERROR_STOP=1"

psql_ < "$ARCHIVE"
check "all archive hashes agree with their bytes" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py bchl --no-archive >/dev/null

# Prove the existing Memorial Cup release can be replayed with the BCHL entrants.
psql_ < "$WHL"
step 251_whl_clubs
HOCKEY_MINOR_CACHE="$MEMORIAL" python3 -I scripts/hockey_minor/season.py memorial --with-whl --no-archive 1968 1969 >/dev/null
step 250_memorial_cup
q "create schema before_bchl;
   create table before_bchl.cup_teams as select t.team_season_id from core.team_season t join core.season s using(season_id) where league_code='memorial';
   create table before_bchl.cup_series as select series_id, source_key from core.series where source_key like 'wpmemorial:series:%';" >/dev/null
step 360_bchl_clubs
step 361_bchl_home_arenas
check "BCHL lists 66 seasons from 1961–62 through 2026–27" "$(q "select count(*) from core.season where league_code='bchl'")" 66
check "the four league names have non-overlapping eras" "$(q "select string_agg(short_name, '/' order by lower(valid_during)) from ref.league_name where league_code='bchl'")" OMJHL/OJHL/BCJHL/BCHL
check "the original Chilliwack Chiefs became the Langley Rivermen" "$(q "select string_agg(full_name, '/' order by first_day) from (select full_name,min(lower(valid_during)) first_day from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='bchl:RICHMOND' group by full_name) n")" 'Richmond Sockeyes/Chilliwack Chiefs/Langley Chiefs/Langley Rivermen'
check "Burnaby and Alberni Valley are one Bulldogs franchise" "$(q "select string_agg(full_name, '/' order by lower(valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='bchl:ALBERNI'")" 'Burnaby Bulldogs/Alberni Valley Bulldogs'
HOCKEY_MINOR_CACHE="$MEMORIAL" python3 -I scripts/hockey_minor/season.py memorial --with-whl --with-bchl --no-archive 1968 1969 >/dev/null
step 250_memorial_cup
step 362_bchl_standings_playoffs
step 363_bchl_national_cup
step 178_alignment
check "BCHL history has 41 franchises and 832 club seasons" "$(q "select count(distinct t.franchise_id) || '/' || count(*) from core.team_season t join core.season s using(season_id) where s.league_code='bchl'")" 41/832
check "783 standings and 425 league playoff matchups" "$(q "select (select count(*) from core.standing where source_key like 'wpbchl:standing:%') || '/' || (select count(*) from core.series where source_key like 'wpbchl:series:%')")" 783/425
check "63 playoff champions and 32 regular-season winners" "$(q "select count(*) filter (where a.kind='championship') || '/' || count(*) filter (where a.kind='team_award') from core.award_winner w join core.award a using(award_id) where a.league_code='bchl'")" 63/32
check "all five Alberta club memberships start in February 2024" "$(q "select count(*) from core.franchise_league where league_code='bchl' and lower(valid_during)='2024-02-01'")" 5
check "2023–24 Surrey won the Fred Page Cup final 4–2" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpbchl:series:2023:Fred Page Cup Final:%'")" 4/2
check "2024–25 Brooks has a published conference rank and division membership" "$(q "select st.conference_rank || '/' || d.name from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpbchl:standing:2024:bchl:BROOKS' and st.division_rank is null")" '2/Interior East Division'
check "2006–07 Penticton finished first overall in its club history" "$(q "select winner_name from core.award_winner where source_key like 'wpbchl:champion:regular:2006:%'")" 'Penticton Vees'
check "2025–26 West Kelowna won the regular season" "$(q "select winner_name from core.award_winner where source_key like 'wpbchl:champion:regular:2025:%'")" 'West Kelowna Warriors'
check "2020–21 five pods and no playoffs" "$(q "select count(distinct d.name) || '/' || (select count(*) from core.series where source_key like 'wpbchl:series:2020:%') from core.team_season t join core.season s using(season_id) join core.division d using(division_id) where s.league_code='bchl' and s.start_year=2020")" 5/0
check "2025–26 Interior East is part of the Interior Conference" "$(q "select d.name || '/' || c.name from core.team_season t join core.season s using(season_id) join core.division d on d.division_id=t.division_id join core.conference c on c.conference_id=t.conference_id join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='bchl' and s.start_year=2025 and f.source_key='bchl:BROOKS'")" 'Interior East Division/Interior Conference'
check "1986 Penticton won the national final as a BCHL franchise" "$(q "select w.winner_name || '/' || f.source_key || '/' || r.higher_seed_wins || '-' || r.lower_seed_wins from core.award_winner w join core.team_season t using(team_season_id) join core.franchise f using(franchise_id) join core.series r on r.season_id=w.season_id where w.source_key='wpcentennial:champion:1985'")" 'Penticton Knights/bchl:PENTICTON/1-0'
check "2018 national entrants include the host and BCHL champion" "$(q "select string_agg(i.full_name, '/' order by i.full_name) from core.team_season t join core.team_season_affiliation a using(team_season_id) join core.franchise_identity i using(franchise_identity_id) join core.season s using(season_id) where s.league_code='centennial' and s.start_year=2017 and a.parent_league_code='bchl'")" 'Chilliwack Chiefs/Wenatchee Wild'
check "2019 national champion Brooks was an AJHL entrant" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='centennial' and s.start_year=2018 and f.source_key='bchl:BROOKS' and not exists (select from core.team_season_affiliation a where a.team_season_id=t.team_season_id and a.parent_league_code='bchl')")" 1
check "national qualifiers use the existing Penticton and Victoria franchises" "$(q "select string_agg(f.source_key, '/' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='memorial' and f.source_key in ('bchl:PENTICTON','whl:PRINCEGEORGE')")" 'bchl:PENTICTON/whl:PRINCEGEORGE'
check "original Memorial Cup team season IDs survive" "$(q "select count(*) from before_bchl.cup_teams b where not exists (select from core.team_season t where t.team_season_id=b.team_season_id)")" 0
check "original Memorial Cup series IDs survive" "$(q "select count(*) from before_bchl.cup_series b where not exists (select from core.series r where (r.series_id,r.source_key)=(b.series_id,b.source_key))")" 0

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(s::text, ',' order by s.team_season_id,s.source_id,s.as_of,s.phase)) from core.standing s;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot)"
for build in 360_bchl_clubs 361_bchl_home_arenas 362_bchl_standings_playoffs 363_bchl_national_cup 250_memorial_cup; do
  step "$build"
done
check "a rerun preserves team seasons, identities, standings, series, awards and venues" "$(snapshot)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('ohl','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index \
  196_title_not_awarded 198_home_venue 199_game_venue 209_venue_game_summary; do
  step "$build"
done
q "select api.refresh()" >/dev/null
for id in 040 051 052 053 093; do
  check "data check $id" "$(psql_ < db/checks/"$id"_*.sql)" ""
done
check "anon sees the 2026 playoff champion" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='bchl'")" 'Brooks Bandits'
check "anon sees both seasons without a Cup" "$(q "set role anon; select count(*) from api.title_not_awarded where league='bchl'")" 2
q "select 'clubs with an arena',count(*) from core.team_season t join core.season s using(season_id) where s.league_code='bchl' and t.home_venue_id is not null;
   select 'national editions and entries',count(distinct s.season_id),count(*) from core.season s join core.team_season t using(season_id)
    join core.team_season_affiliation a using(team_season_id) where s.league_code='centennial' and a.parent_league_code='bchl';
   select 'archive files',count(*) from legacy_files.raw_archive;"
check "anon sees the 1973–74 White Rock move" "$(q "set role anon; select count(*) from api.season_note where league='bchl' and year=1973 and note_en like '%White Rock Centennials%'")" 1
echo "$passed BCHL checks passed"
