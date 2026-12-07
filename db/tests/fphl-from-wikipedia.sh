#!/bin/bash
# Replay the archived FPHL evidence on a disposable Postgres.
# Usage: SCRATCH_PORT=7748 bash db/tests/fphl-from-wikipedia.sh <raw cache> <archive SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-fphl-test}"
PORT="${SCRATCH_PORT:-7748}"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:5432" postgres:17-alpine >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
for _ in $(seq 1 60); do
  if pg_isready -h 127.0.0.1 -p "$PORT" -U postgres -d spx_stats >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
pg_isready -h 127.0.0.1 -p "$PORT" -U postgres -d spx_stats >/dev/null
export HOCKEY_MINOR_PSQL="psql -X -q -h 127.0.0.1 -p $PORT -U postgres -d spx_stats -v ON_ERROR_STOP=1"
export HOCKEY_MINOR_CACHE="$RAW" HOCKEY_MINOR_OFFLINE=1 PYTHONDONTWRITEBYTECODE=1
psql_() { psql -X -q -t -A -h 127.0.0.1 -p "$PORT" -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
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
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done

psql_ < "$ARCHIVE"
check "the archive contains 21 source and metadata files" "$(q "select count(*) from legacy_files.raw_archive")" 21
check "the stored bytes match every SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py fphl --no-archive
loads() {
  for build in 340_fphl_clubs 341_fphl_home_arenas 342_fphl_standings_playoffs; do
    step "$build"
  done
}
loads
step 221_row_id_map
check "17 seasons, 44 franchises, 145 club seasons, 139 club seasons with home arenas" "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) || '/' || count(*) || '/' || count(t.home_venue_id) from core.season s join core.team_season t using (season_id) where s.league_code='fphl'")" 17/44/145/139
check "69 identities" "$(q "select count(*) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key like 'fphl:%'")" 69
check "44 Wikidata club links" "$(q "select count(*) from core.external_id e join core.franchise f on f.franchise_id=e.entity_id join meta.source m on m.source_id=e.source_id where f.source_key like 'fphl:%' and e.entity_kind='franchise' and m.code='wikidata'")" 44
check "Berkshire and Dayton Demolition share one franchise" "$(q "select string_agg(i.full_name, '/' order by lower(i.valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='fphl:BATTALION'")" "Berkshire Battalion/Dayton Demolition"
check "the Privateers moved from Alexandria Bay to Watertown" "$(q "select string_agg(i.location || ': ' || n.name,' / ' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='fphl' and s.start_year in (2010,2012) and i.full_name='Thousand Islands Privateers'")" "Alexandria Bay: Bonnie Castle Recreation Center / Watertown: Watertown Municipal Arena"
check "the league used FHL then FPHL" "$(q "select string_agg(short_name, '/' order by lower(valid_during) nulls first) from ref.league_name where league_code='fphl'")" FHL/FPHL
check "123 standings, 64 series, 15 postseason champions and 16 regular season champions" "$(q "select (select count(*) from core.standing where source_key like 'wpfphl:standing:%') || '/' || (select count(*) from core.series where source_key like 'wpfphl:series:%') || '/' || (select count(*) from core.award_winner w join core.award a using(award_id) where a.league_code='fphl' and a.kind='championship') || '/' || (select count(*) from core.award_winner w join core.award a using(award_id) where a.code='fphl_regular_champion')")" 123/64/15/16
check "2012 Outlaws: 40 regulation wins and 43 total wins" "$(q "select regulation_wins || '/' || wins from core.standing where source_key='wpfphl:standing:2011:fphl:OUTLAWS'")" 40/43
check "2012–13 Outlaws and Blues records merge without claiming a rank" "$(q "select games_played || '/' || wins || '/' || coalesce(league_rank::text, 'unknown') from core.standing where source_key='wpfphl:standing:2012:fphl:OUTLAWS'")" 45/23/unknown
check "2025 wild cards count wins instead of goals" "$(q "select count(*) from core.series where source_key like 'wpfphl:series:2024:Wild Card:%' and higher_seed_wins=1 and lower_seed_wins=0")" 2
check "2025–26 Monroe preserves the published 56 games separately from 66 decisions" "$(q "select (games_played is null)::text || '/' || (extra->>'published_games_played') || '/' || (wins+losses+ot_losses) from core.standing where source_key='wpfphl:standing:2025:fphl:MONROE'")" true/56/66
check "2021 Ignite Cup: Columbus swept Elmira 3–0" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key = 'wpfphl:series:2020:Ignite Cup Final:fphl:COLUMBUS:fphl:ENFORCERS'")" 3/0
check "2026 Commissioner’s Cup: Binghamton beat Pee Dee 3–1" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key = 'wpfphl:series:2025:Commissioner''s Cup Final:fphl:BINGHAMTON:fphl:RIVERSHARKS'")" 3/1
check "2026–27 placeholders do not become standings" "$(q "select count(*) from core.standing where source_key like 'wpfphl:standing:2026:%'")" 0

snapshot() {
  q "select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;
     select md5(string_agg(s::text, ',' order by s.series_id)) from core.series s;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(s::text, ',' order by s.team_season_id)) from core.standing s;"
}
before="$(snapshot)"
python3 -I scripts/hockey_minor/season.py fphl --no-archive >/dev/null
loads
check "archive replay preserves identities, franchises, venues, standings, series and awards" "$(snapshot)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values
     ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('whl','hockey'),('ohl','hockey'),('memorial','hockey'),('mlb','baseball'),('cfl','football')
   on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 178_alignment \
  179_abbreviations 183_season_notes 190_player_index 191_team_season_index 192_team_index \
  196_title_not_awarded 198_home_venue 199_game_venue 209_venue_game_summary; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "the 2026–27 team table supplies four divisions and two conferences" "$(q "select count(distinct division_id) || '/' || count(distinct conference_id) || '/' || count(division_id) from core.team_season join core.season using(season_id) where league_code='fphl' and start_year=2026")" 4/2/17
check "2020 and 2021 title gaps survive, with the Ignite Cup visible to anon" "$(q "set role anon; select (select count(*) from api.title_not_awarded where league='fphl') || '/' || (select champion from api.season_summary where league='fphl' and year=2020)")" "2/Columbus River Dragons"
for id in 040 051 052 053 093; do
  check "data check $id" "$(psql_ < db/checks/"$id"_*.sql)" ""
done
echo "$passed FPHL checks passed"
