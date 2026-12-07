#!/bin/bash
# Replay the QMJHL and Memorial Cup source over the Ontario and WHL loads on disposable Postgres.
# Usage: bash db/tests/qmjhl-from-wikipedia.sh <combined raw cache> <archive SQL> <Ontario load SQL> <WHL load SQL> <WHL Cup load SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
ONTARIO="${3:?pass the Ontario load SQL}"
WESTERN="${4:?pass the WHL load SQL}"
BASELINE="${5:?pass the WHL Memorial Cup load SQL}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-qmjhl-test}"
PORT="${SCRATCH_PORT:-7746}"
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
check "QMJHL archive contains 208 source and metadata files" "$(q "select count(*) from legacy_files.raw_archive")" 208
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"

# Load the already handed-off Ontario and Western seasons before the Quebec source.
psql_ < "$ONTARIO"
psql_ < "$WESTERN"
psql_ < "$BASELINE"
for build in 247_ohl_clubs 248_ohl_home_arenas 249_ohl_standings_playoffs \
  251_whl_clubs 252_whl_home_arenas 253_whl_standings_playoffs 250_memorial_cup; do
  step "$build"
done
q "create schema replay;
   create table replay.cup_teams as select t.team_season_id from core.team_season t join core.season s using(season_id) where s.league_code='memorial';
   create table replay.cup_series as select series_id,source_key from core.series where source_key like 'wpmemorial:series:%';
   create table replay.identities as select franchise_identity_id from core.franchise_identity;" >/dev/null
check "Western baseline has 470 Memorial Cup matchups" "$(q "select count(*) from replay.cup_series")" 470

python3 -I scripts/hockey_minor/season.py qmjhl --no-archive >/dev/null
python3 -I scripts/hockey_minor/season.py memorial --with-whl --with-qmjhl --no-archive $(seq 1970 2026) >/dev/null
loads() {
  for build in 254_qmjhl_clubs 255_qmjhl_home_arenas 256_qmjhl_standings_playoffs 250_memorial_cup; do
    step "$build"
  done
}
loads
step 178_alignment
step 196_title_not_awarded

check "58 seasons, 26 franchise lineages and 827 club seasons" "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) || '/' || count(t.team_season_id) from core.season s left join core.team_season t using(season_id) where s.league_code='qmjhl'")" 58/26/827
check "826 dated home-venue assignments" "$(q "select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='qmjhl' and t.home_venue_id is not null")" 826
check "766 CHL affiliations start in 1975–76" "$(q "select count(*) || '/' || min(s.start_year) from core.team_season_affiliation a join core.team_season t using(team_season_id) join core.season s using(season_id) where s.league_code='qmjhl' and a.parent_league_code='chl'")" 766/1975
check "two Remparts franchises have separate Wikidata items" "$(q "select string_agg(f.source_key || '/' || x.external_key, ',' order by f.source_key) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id join meta.source s on s.source_id=x.source_id where x.entity_kind='franchise' and s.code='wikidata' and x.external_key in ('Q125931972','Q405705')")" "qmjhl:COLLEGE/Q125931972,qmjhl:REMPARTS/Q405705"
check "two Castors franchises have separate Wikidata items" "$(q "select string_agg(f.source_key || '/' || x.external_key, ',' order by f.source_key) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id join meta.source s on s.source_id=x.source_id where x.entity_kind='franchise' and s.code='wikidata' and x.external_key in ('Q132159996','Q917155')")" "qmjhl:MAINEIACS/Q917155,qmjhl:OCEANIC/Q132159996"
check "Cornwall plays in both leagues with one franchise ID" "$(q "select count(distinct t.franchise_id) || '/' || count(distinct s.league_code) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where s.league_code in ('ohl','qmjhl') and i.full_name='Cornwall Royals'")" 1/2
check "Montréal Junior Canadiens and Rouyn-Noranda share one lineage" "$(q "select string_agg(i.full_name, ' / ' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) join core.franchise f on f.franchise_id=t.franchise_id where f.source_key='ohl:MONTREAL' and (s.league_code,s.start_year) in (('ohl',1971),('qmjhl',1996))")" "Montreal Junior Canadiens / Rouyn-Noranda Huskies"
check "the QMJHL changes name on December 14, 2023" "$(q "select name from ref.league_name where league_code='qmjhl' and valid_during @> date '2023-12-14'")" "Quebec Maritimes Junior Hockey League"
check "Shawinigan moves arenas during 2008–09" "$(q "select string_agg(n.name, ' / ' order by lower(v.valid_during)) from core.franchise_venue v join core.franchise f using(franchise_id) join core.venue_name n using(venue_id) where f.source_key='qmjhl:CATARACTES' and v.valid_during && daterange('2008-07-01','2009-07-01')")" "Aréna Jacques Plante / Centre Gervais Auto"
check "the Plattsburgh Pioneers standings preserve 17 games" "$(q "select games_played from core.standing where source_key='wpqmjhl:standing:1984:qmjhl:PIONEERS'")" 17

check "827 standings, 594 league playoff series and 56 champions" "$(q "select (select count(*) from core.standing where source_key like 'wpqmjhl:standing:%') || '/' || (select count(*) from core.series where source_key like 'wpqmjhl:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpqmjhl:champion:%')")" 827/594/56
check "the 2026–27 standings retain the November 28 snapshot" "$(q "select count(*) || '/' || min(as_of) || '/' || bool_or(is_final) from core.standing where source_key like 'wpqmjhl:standing:2026:%'")" 18/2026-11-28/false
check "Hull leads the 1999–2000 Lebel Conference West Division" "$(q "select c.name || '/' || d.name || '/' || st.division_rank from core.standing st join core.team_season t using(team_season_id) join core.conference c on c.conference_id=t.conference_id join core.division d using(division_id) where st.source_key='wpqmjhl:standing:1999:qmjhl:OLYMPIQUES'")" "Lebel Conference/West Division/1"
check "2008–09 keeps separately published division and league ranks" "$(q "select d.name || '/' || st.division_rank || '/' || st.league_rank from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpqmjhl:standing:2008:qmjhl:VOLTIGEURS'")" "Division Telus Centre/1/1"
check "2026–27 keeps published conference ranks" "$(q "select c.name || '/' || st.conference_rank from core.standing st join core.team_season t using(team_season_id) join core.conference c using(conference_id) where st.source_key='wpqmjhl:standing:2026:qmjhl:WILDCATS'")" "Eastern Conference/7"
check "1972 President’s Cup excludes the tie from Cornwall’s wins" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpqmjhl:series:1971:President''s Cup Final:%'")" 4/2
check "1986 President’s Cup final was a five-game sweep" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpqmjhl:series:1985:President''s Cup Final:%'")" 5/0
check "1992 final records the conflict between English Wikipedia articles" "$(q "select count(*) from meta.data_issue where entity_key='wpqmjhl:series:1991:final' and issue like '%4–3%4–2%'")" 1
check "2016 game boxes recover Saint John’s first-round series" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpqmjhl:series:2015:Round 1:%REGIMENT:%SEADOGS'")" 4/1
check "2026 Gilles-Courteau Trophy final was Chicoutimi 4–2" "$(q "select i.full_name || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where r.source_key like 'wpqmjhl:series:2025:Gilles-Courteau Trophy Final:%'")" "Chicoutimi Saguenéens/4/2"
check "2019–20 has no Cup and 2020–21 has a champion" "$(q "select (select count(*) from core.title_not_awarded where league_code='qmjhl' and start_year=2019) || '/' || (select winner_name from core.award_winner where source_key='wpqmjhl:champion:2020')")" "1/Victoriaville Tigres"

check "93 Memorial Cup editions, 320 entrants, 472 matchups and 91 champions" "$(q "select (select count(*) from core.season where league_code='memorial') || '/' || (select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='memorial') || '/' || (select count(*) from core.series where source_key like 'wpmemorial:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpmemorial:champion:%')")" 93/320/472/91
check "all 69 QMJHL Cup appearances reuse a QMJHL club season's franchise" "$(q "select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='memorial' and exists (select from core.team_season j join core.season y using(season_id) where y.league_code='qmjhl' and y.start_year=s.start_year and j.franchise_id=t.franchise_id)")" 69
check "1970 Quebec beat Charlottetown 4–2 in the national quarterfinal" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpmemorial:series:1969:Quarter-finals:%charlottetown%quebec remparts'")" 4/2
check "2006 final has two QMJHL franchise IDs" "$(q "select a.source_key || '/' || b.source_key || '/' || r.higher_seed_wins || '/' || r.lower_seed_wins from core.series r join core.team_season x on x.team_season_id=r.winner_team_season_id join core.team_season y on y.team_season_id=r.lower_seed_team_season_id join core.franchise a on a.franchise_id=x.franchise_id join core.franchise b on b.franchise_id=y.franchise_id where r.source_key like 'wpmemorial:series:2005:Final:%'")" "qmjhl:REMPARTS/qmjhl:WILDCATS/1/0"
check "original tournament team IDs survive" "$(q "select count(*) from replay.cup_teams o where not exists (select from core.team_season t where t.team_season_id=o.team_season_id)")" 0
check "original tournament series IDs and keys survive" "$(q "select count(*) from replay.cup_series o where not exists (select from core.series r where (r.series_id,r.source_key)=(o.series_id,o.source_key))")" 0
check "original identities, including Cornwall fragments, survive" "$(q "select count(*) from replay.identities o where not exists (select from core.franchise_identity i where i.franchise_identity_id=o.franchise_identity_id)")" 0

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(st::text, ',' order by st.team_season_id, st.as_of)) from core.standing st;"
}
before="$(snapshot)"
loads
check "rerun preserves team seasons, identities, venues, series, awards and standings" "$(snapshot)" "$before"
for id in 040 051 052 093 104; do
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
check "anon sees the 2026 champion" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='qmjhl'")" "Chicoutimi Saguenéens"
check "anon sees the 2019–20 title gap" "$(q "set role anon; select count(*) from api.title_not_awarded where league='qmjhl' and year=2019")" 1
check "the Plattsburgh and pandemic season notes loaded" "$(q "select count(*) from core.season_note n join core.season s using(season_id) where s.league_code='qmjhl'")" 3
echo "$passed QMJHL checks passed"
