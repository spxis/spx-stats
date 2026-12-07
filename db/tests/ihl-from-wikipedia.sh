#!/bin/bash
# Replay the archived IHL source and test both IHL eras on a disposable Postgres.
# Usage: bash db/tests/ihl-from-wikipedia.sh <raw cache> <archive SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-ihl-test}"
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
check "every source file is archived" "$(q "select count(*) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')"

# Reuse the older league fixtures so the IHL includes franchises already present in the AHL and ECHL.
psql_ < db/tests/ahl-fixture.sql >/dev/null
psql_ < db/tests/echl-fixture.sql >/dev/null
step 229_ahl_from_wikipedia
step 233_echl_from_wikipedia
psql_ < db/tests/echl-nhl-fixture.sql
python3 -I scripts/hockey_minor/season.py ihl --no-archive >/dev/null
python3 -I scripts/hockey_minor/season.py ihl2 --no-archive >/dev/null
step 244_ihl_clubs
step 245_ihl_club_details
step 246_ihl_standings_playoffs
step 178_alignment

check "56 original seasons and three revival seasons" "$(q "select count(*) filter (where league_code='ihl') || '/' || count(*) filter (where league_code='ihl2') from core.season")" 56/3
check "519 club seasons in 62 distinct competition entries" "$(q "select count(*) || '/' || count(distinct franchise_id) from core.team_season join core.season using (season_id) where league_code in ('ihl','ihl2')")" 519/62
check "all 519 standings rows are in core and visible as anon" "$(q "set role anon; select count(*) from api.standings where league in ('ihl','ihl2')")" 519
check "500 original and 19 revival standings" "$(q "select count(*) filter (where source_key like 'wpihl:standing:%') || '/' || count(*) filter (where source_key like 'wpihl2:standing:%') from core.standing")" 500/19
check "318 original and nine revival series" "$(q "select count(*) filter (where source_key like 'wpihl:series:%') || '/' || count(*) filter (where source_key like 'wpihl2:series:%') from core.series")" 318/9
check "59 seasons have a linked Turner Cup champion" "$(q "select count(*) from core.award_winner where source_key ~ '^wpihl2?:turner:' and team_season_id is not null")" 59
check "every published final winner is the champion" "$(q "select count(*) from core.series r join core.award_winner w using (season_id) where r.source_key ~ '^wpihl2?:series:' and w.source_key ~ '^wpihl2?:turner:' and r.round_label ~ '^(Turner Cup )?Finals?$' and w.team_season_id = r.winner_team_season_id")" 59
check "two final-score discrepancies are preserved as data issues" "$(q "select count(*) from meta.data_issue where issue like 'IHL playoffs:%'")" 2
check "all standings game counts balance" "$(psql_ < db/checks/040_standings_games_played.sql)" ""
check "alignment is complete wherever the season prints a division or conference" "$(q "select count(*) from ($(sed '/^[[:space:]]*--/d; s/;$//' db/checks/052_alignment_missing.sql)) x where league_code in ('ihl','ihl2')")" 0
check "2000–01 has two conferences and no divisions" "$(q "select count(distinct conference_id) || '/' || count(distinct division_id) from core.team_season join core.season using(season_id) where league_code='ihl' and start_year=2000")" 2/0
check "Detroit Auto Club won the 1946 final 2–1" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpihl:series:1945:Turner Cup Final:%' and winner_team_season_id in (select t.team_season_id from core.team_season t join core.franchise f using(franchise_id) where f.source_key='ihl:DETROITAUTO')")" 2/1
check "Orlando won the last original final 4–1" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpihl:series:2000:Turner Cup Final:%' and winner_team_season_id in (select t.team_season_id from core.team_season t join core.franchise f using(franchise_id) where f.source_key='ihl:ORLANDOIHL')")" 4/1
check "Fort Wayne won the 2010 revival final 4–1" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpihl2:series:2009:Turner Cup Final:%' and winner_team_season_id in (select t.team_season_id from core.team_season t join core.franchise f using(franchise_id) where f.source_key='echl:KOMETS')")" 4/1
check "the source's two Toledo teams in 1948 have distinct division places" "$(q "select count(distinct t.division_id) from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id) where s.league_code='ihl' and s.start_year=1948 and f.source_key like 'ihl:TOLEDOMERC%'")" 2
check "the original Fort Wayne club moved to Albany, while the Flint Spirits became the new Komets" "$(q "select string_agg(i.full_name || '=' || f.source_key, ',' order by i.full_name) from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id) join core.franchise_identity i using (franchise_identity_id) where s.league_code='ihl' and s.start_year=1990 and i.full_name in ('Albany Choppers','Fort Wayne Komets')")" "Albany Choppers=ihl:KOMETS1952,Fort Wayne Komets=echl:KOMETS"
check "the Kalamazoo namesake teams are separate" "$(q "select count(distinct f.franchise_id) from core.franchise f where f.source_key in ('ihl:KALAMAZOO1974','echl:KALAMAZOO')")" 2
check "Grand Rapids: Van Andel Arena, Ottawa parent and existing AHL franchise" "$(q "select v.name || '/' || a.label || '/' || f.source_key from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id) join core.venue_name v on v.venue_id=t.home_venue_id join core.team_season_affiliation a using (team_season_id) where s.league_code='ihl' and s.start_year=2000 and f.source_key='ahl:GRGRIFFINS' and a.parent_franchise_id is not null")" "Van Andel Arena/OTT/ahl:GRGRIFFINS"
check "known arena dates cover 473 club seasons" "$(q "select count(*) from core.team_season join core.season using (season_id) where league_code in ('ihl','ihl2') and home_venue_id is not null")" 473
check "104 affiliation lines including 86 resolved NHL links" "$(q "select count(*) || '/' || count(parent_franchise_id) from core.team_season_affiliation join core.team_season using (team_season_id) join core.season using (season_id) where league_code in ('ihl','ihl2')")" 104/86
check "82 IHL club items linked without creating AHL/ECHL duplicates" "$(q "select count(*) from core.external_id where entity_kind='franchise' and source_id=(select source_id from meta.source where code='wikidata')")" 82

ids() {
  q "select md5(string_agg(k, ',' order by k)) from (
    select 't:' || t.team_season_id || ':' || t.franchise_id || ':' || t.franchise_identity_id || ':' || coalesce(t.home_venue_id,0) as k from core.team_season t join core.season s using (season_id) where s.league_code in ('ihl','ihl2')
    union all select 'r:' || series_id || ':' || source_key from core.series where source_key ~ '^wpihl2?:series:'
    union all select 'c:' || award_winner_id || ':' || source_key from core.award_winner where source_key ~ '^wpihl2?:turner:'
    union all select 'v:' || venue_id || ':' || source_key from core.venue
  ) ids"
}
before="$(ids)"
step 229_ahl_from_wikipedia
step 233_echl_from_wikipedia
check "an AHL/ECHL rerun preserves IHL clubs and ids" "$(ids)" "$before"
step 244_ihl_clubs
step 245_ihl_club_details
step 246_ihl_standings_playoffs
step 178_alignment
check "an IHL rerun preserves ids and counts" "$(ids)" "$before"
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 198_home_venue 209_venue_game_summary; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "the five IHL season notes are published" "$(q "select count(*) from core.season_note n join core.season s using (season_id) where s.league_code='ihl'")" 5
check "season summary agrees with the build" "$(psql_ < db/checks/053_season_summary_current.sql)" ""
check "anon sees the two league records and their last champions" "$(q "set role anon; select string_agg(league || ':' || champion, ',' order by league) from api.season_summary where (league,year) in (('ihl',2000),('ihl2',2009))")" "ihl:Orlando Solar Bears,ihl2:Fort Wayne Komets"
printf '%s IHL scratch checks passed\n' "$passed"
