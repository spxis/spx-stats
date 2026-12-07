#!/bin/bash
# Replay the archived Ontario hockey source and test Ontario and Memorial Cup seasons on a disposable Postgres.
# Usage: bash db/tests/ohl-from-wikipedia.sh <raw cache> <archive SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-ohl-test}"
PORT="${SCRATCH_PORT:-7749}"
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
check "every source file is archived" "$(q "select count(*) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')"

# The existing hockey leagues exercise shared checks and after-load steps.
psql_ < db/tests/ahl-fixture.sql >/dev/null
psql_ < db/tests/echl-fixture.sql >/dev/null
step 229_ahl_from_wikipedia
step 233_echl_from_wikipedia
psql_ < db/tests/echl-nhl-fixture.sql
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py ohl --no-archive >/dev/null
python3 -I scripts/hockey_minor/season.py memorial --no-archive >/dev/null
q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('mlb','baseball'),('cfl','football'),('whl','hockey'),('sphl','hockey'),('nahl','hockey'),('fphl','hockey'),('sjhl','hockey'),('mjhl','hockey') on conflict do nothing;" >/dev/null

loads() {
  for build in 247_ohl_clubs 248_ohl_home_arenas 249_ohl_standings_playoffs 250_memorial_cup; do
    step "$build"
  done
}
loads
step 178_alignment
check "94 Ontario seasons, 52 franchises and 1,288 club seasons" "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) || '/' || count(t.team_season_id) from core.season s left join core.team_season t using(season_id) where s.league_code='ohl'")" 94/52/1288
check "1,236 Ontario club season arena assignments" "$(q "select count(*) from core.team_season join core.season using(season_id) where league_code='ohl' and home_venue_id is not null")" 1236
check "74 club Wikidata item links" "$(q "select count(*) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id join meta.source s on s.source_id=x.source_id where x.entity_kind='franchise' and f.source_key like 'ohl:%' and s.code='wikidata'")" 74
check "898 CHL affiliations" "$(q "select count(*) from core.team_season_affiliation where parent_league_code='chl'")" 898
check "Belleville and Brantford share the Bulldogs franchise" "$(q "select string_agg(i.full_name || '/' || n.name, ', ' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) join core.venue_name n on n.venue_id=t.home_venue_id join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='ohl' and s.start_year in (1981,2023) and f.source_key='ohl:BULLDOGS'")" "Belleville Bulls/CAA Arena, Brantford Bulldogs/Brantford Civic Centre"
check "two Niagara Falls Flyers lineages" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Niagara Falls Flyers'")" 2
check "Ontario has 1,283 standings, 719 playoff series and 91 champions" "$(q "select (select count(*) from core.standing where source_key like 'wpohl:standing:%') || '/' || (select count(*) from core.series where source_key like 'wpohl:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpohl:robertson:%')")" 1283/719/91
check "2026-27 is a dated in-progress snapshot" "$(q "select count(*) || '/' || min(as_of) || '/' || bool_or(is_final) from core.standing where source_key like 'wpohl:standing:2026:%'")" "20/2026-12-06/false"
check "completed 2022–23 standings retain the source date" "$(q "select count(*) || '/' || min(as_of) || '/' || bool_and(is_final) from core.standing where source_key like 'wpohl:standing:2022:%'")" "20/2023-03-26/true"
check "early divisions include non-playing entries where the source names the group" "$(q "select d.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.division d using(division_id) where s.league_code='ohl' and s.start_year=1933 and f.source_key='ohl:WINDSORWANDERERS'")" "Group 11B"
check "modern alignment uses two conferences and four divisions" "$(q "select count(distinct conference_id) || '/' || count(distinct division_id) from core.team_season join core.season using(season_id) where league_code='ohl' and start_year=2026")" 2/4
check "1934 Robertson Cup, St. Michael's 2–0" "$(q "select i.full_name || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where r.source_key like 'wpohl:series:1933:J. Ross Robertson Cup Final:%'")" "Toronto St. Michael's Majors/2/0"
check "the 1935 default records the champion with no invented wins" "$(q "select i.full_name || '/' || (higher_seed_wins is null) from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where r.source_key like 'wpohl:series:1934:J. Ross Robertson Cup Final:%'")" "Kitchener Greenshirts/true"
check "2026 Robertson Cup, Kitchener 4–0" "$(q "select i.full_name || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where r.source_key like 'wpohl:series:2025:J. Ross Robertson Cup Final:%'")" "Kitchener Rangers/4/0"
check "no final standings arithmetic regressions" "$(psql_ < db/checks/040_standings_games_played.sql)" ""
check "no Ontario club missing published alignment" "$(q "select count(*) from ($(sed '/^[[:space:]]*--/d; s/;$//' db/checks/052_alignment_missing.sql)) x where league_code='ohl'")" 0
check "93 Memorial Cup editions, 315 entrants, 467 series and 91 champions" "$(q "select (select count(*) from core.season where league_code='memorial') || '/' || (select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='memorial') || '/' || (select count(*) from core.series where source_key like 'wpmemorial:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpmemorial:champion:%')")" 93/315/467/91
check "1967 championship bracket and champions list produce one final" "$(q "select string_agg(round_name || ':' || winner_wins || '/' || loser_wins, ',' order by round_name) from legacy_wikipedia_hockey_minor.series where league='memorial' and season=1966 and winner='Toronto Marlboros' and loser='Port Arthur Marrs'")" "Final:4/1"
check "the 1934 Eastern final preserves aggregate goals and unknown game wins" "$(q "select round_label || '/' || (higher_seed_wins is null) from core.series where source_key like 'wpmemorial:series:1933:Eastern Final:%'")" "Memorial Cup Eastern Final (total goals 19–4)/true"
check "102 Ontario appearances in the national tournament" "$(q "select count(*) from legacy_wikipedia_hockey_minor.team_season where league='memorial' and affiliation='ohl'")" 102
check "2017 Memorial Cup, Windsor over Erie 1–0 with the same Ontario franchise ids" "$(q "select x.source_key || '/' || y.source_key || '/' || r.higher_seed_wins || '/' || r.lower_seed_wins from core.series r join core.team_season w on w.team_season_id=r.winner_team_season_id join core.team_season l on l.team_season_id=r.lower_seed_team_season_id join core.franchise x on x.franchise_id=w.franchise_id join core.franchise y on y.franchise_id=l.franchise_id where r.source_key like 'wpmemorial:series:2016:Final:%'")" "ohl:WINDSOR1975/ohl:ERIE/1/0"
check "split round robin games have no winner" "$(q "select count(*) from core.series where source_key like 'wpmemorial:series:%' and higher_seed_wins=lower_seed_wins and winner_team_season_id is not null")" 0
check "1981 final disagreement retains the tournament game score and is recorded" "$(q "select winner_goals || '/' || loser_goals || '/' || (select count(*) from meta.data_issue where entity_key='wpmemorial:results:1980') from legacy_wikipedia_hockey_minor.series where league='memorial' and season=1980 and round_name='Final'")" "8/2/1"

ids() {
  q "select md5(string_agg(k, ',' order by k)) from (
    select 't:' || t.team_season_id || ':' || t.franchise_id || ':' || coalesce(t.franchise_identity_id,0) || ':' || coalesce(t.home_venue_id,0) as k from core.team_season t join core.season s using (season_id) where s.league_code in ('ohl','memorial')
    union all select 'r:' || series_id || ':' || source_key from core.series where source_key like 'wpohl:%' or source_key like 'wpmemorial:%'
    union all select 'c:' || award_winner_id || ':' || source_key from core.award_winner where source_key like 'wpohl:%' or source_key like 'wpmemorial:%'
    union all select 'v:' || venue_id || ':' || source_key from core.venue
  ) kept"
}
before="$(ids)"
loads
step 178_alignment
check "rerun keeps club, arena, series and champion ids" "$(ids)" "$before"
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises   175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations   183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded   198_home_venue 199_game_venue 209_venue_game_summary; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "the four pandemic title gaps are published" "$(q "set role anon; select count(*) from api.title_not_awarded where league in ('ohl','memorial')")" 4
check "season summary agrees with the build" "$(psql_ < db/checks/053_season_summary_current.sql)" ""
check "anon sees the last two championships" "$(q "set role anon; select string_agg(league || ':' || champion, ',' order by league) from api.season_summary where year=2025 and league in ('ohl','memorial')")" "memorial:Kitchener Rangers,ohl:Kitchener Rangers"
printf '%s Ontario hockey scratch checks passed\n' "$passed"
