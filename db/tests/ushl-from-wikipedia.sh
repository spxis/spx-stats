#!/bin/bash
# Replay the USHL source cache on a disposable Postgres.
# Usage: bash db/tests/ushl-from-wikipedia.sh <raw cache> <archive SQL>
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="$(cd "$(dirname "${2:?pass the SQL produced by scripts/archive_raw.py}")" && pwd)/$(basename "$2")"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
NAME="${SCRATCH_NAME:-spx-scratch-ushl-test}"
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
check "archive files match stored SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"

# The previous IHL and AHL builds already own these two franchises.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikipedia','Wikipedia','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key)
     select 'hockey',source_id,x from meta.source cross join unnest(array['ahl:MILADMIRALS','ihl:DESMOINES']) x where code='wikipedia';" >/dev/null
python3 -I scripts/hockey_minor/season.py ushl --no-archive >/dev/null
clubs() {
  step 280_ushl_clubs
  step 281_ushl_home_arenas
}
clubs
check "65 seasons, 46 franchise histories and 700 club seasons" "$(q "select count(distinct season_id)||'/'||count(distinct franchise_id)||'/'||count(team_season_id) from core.team_season join core.season using(season_id) where league_code='ushl'")" 65/46/700
check "592 club seasons with dated home arenas" "$(q "select count(*) from core.team_season join core.season using(season_id) where league_code='ushl' and home_venue_id is not null")" 592
check "1980 Waterloo split and name continuity" "$(q "select string_agg(f.source_key||'='||i.full_name,'/' order by f.source_key,s.start_year) from core.team_season t join core.franchise f using(franchise_id) join core.franchise_identity i using(franchise_identity_id) join core.season s using(season_id) where s.league_code='ushl' and s.start_year between 1979 and 1980 and f.source_key in ('ushl:WATERLOO1','ushl:WATERLOO2')")" "ushl:WATERLOO1=Waterloo Black Hawks/ushl:WATERLOO1=Dubuque Fighting Saints/ushl:WATERLOO2=Hennepin Nordiques/ushl:WATERLOO2=Waterloo Black Hawks"
check "Austin, Rochester and Muskegon share the reactivated franchise" "$(q "select string_agg(i.full_name,'/' order by s.start_year) from core.team_season t join core.franchise f using(franchise_id) join core.franchise_identity i using(franchise_identity_id) join core.season s using(season_id) where s.league_code='ushl' and s.start_year in (1984,1985,2010) and f.source_key='ushl:AUSTIN'")" "Austin Mavericks/Rochester Mustangs/Muskegon Lumberjacks"
check "reuses the AHL Milwaukee and IHL Des Moines franchises" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='ushl' and f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')")" 6
check "36 club Wikidata items" "$(q "select count(*) from core.external_id x join core.franchise f on f.franchise_id=x.entity_id where x.entity_kind='franchise' and (f.source_key like 'ushl:%' or f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')) ")" 36
check "the Chicago Steel used Fox Valley through 2025–26" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='ushl' and s.start_year=2025 and f.source_key='ushl:CHICAGO'")" "Fox Valley Ice Arena"

check "the shared Waterloo Wikidata item has no franchise assignment" "$(q "select count(*) from core.external_id where entity_kind='franchise' and external_key='Q426189'")" 0
check "the eras distinguish senior, mixed and both junior tiers" "$(q "select string_agg(notes,'/' order by start_year) from core.season where league_code='ushl' and start_year in (1961,1977,1979,2002)")" "Senior hockey/Senior and junior hockey/Tier II junior hockey/Tier I junior hockey"

competition() {
  step 282_ushl_standings_playoffs
  step 178_alignment
}
competition
check "700 standings and 340 playoff matchups" "$(q "select (select count(*) from core.standing where source_key like 'wpushl:standing:%')||'/'||(select count(*) from core.series where source_key like 'wpushl:series:%')")" 700/340
check "64 playoff champions and 48 Anderson Cup winners" "$(q "select count(*) filter (where source_key like 'wpushl:champion:%')||'/'||count(*) filter (where source_key like 'wpushl:anderson:%') from core.award_winner")" 64/48
check "2004–05 Anderson Cup was shared" "$(q "select string_agg(winner_name,'/' order by winner_name) from core.award_winner where source_key like 'wpushl:anderson:2004:%'")" "Cedar Rapids RoughRiders/Omaha Lancers"
check "2002–03 Anderson Cup went to Lincoln with 83 standings points" "$(q "select a.winner_name||'/'||w.points from core.award_winner a join core.standing w using(team_season_id) where a.source_key like 'wpushl:anderson:2002:%'")" "Lincoln Stars/83"
check "the pandemic cancelled the 2019–20 Clark Cup and Chicago won the Anderson Cup" "$(q "select string_agg(winner_name,'/') from core.award_winner where source_key like 'wpushl:anderson:2019:%' and not exists (select 1 from core.award_winner where source_key='wpushl:champion:2019')")" "Chicago Steel"
check "1979 Hennepin final is known without game-win totals" "$(q "select count(*) from core.series where source_key like 'wpushl:series:1979:%' and higher_seed_wins is null and lower_seed_wins is null")" 1
check "1981–82 round-robin matchups precede the final" "$(q "select count(*)||'/'||max(round_number) from core.series where source_key like 'wpushl:series:1981:%' and round_label like 'Round Robin%'")" 9/1
check "Omaha won the 1994 final 3–2 per the club history and Cup list" "$(q "select i.full_name||'/'||higher_seed_wins||'/'||lower_seed_wins from core.series x join core.team_season t on t.team_season_id=x.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where x.source_key like 'wpushl:series:1993:Clark Cup Final:%'")" "Omaha Lancers/3/2"
check "Lincoln's 1997 final was four game wins from per-game scores" "$(q "select higher_seed_wins||'/'||lower_seed_wins from core.series where source_key like 'wpushl:series:1996:Clark Cup Final:%'")" 4/0
check "the 2007 championship game is one win and the 3–0 score" "$(q "select higher_seed_wins||'/'||lower_seed_wins||'/'||round_label from core.series where source_key like 'wpushl:series:2006:Clark Cup Final:%'")" "1/0/Clark Cup Final (single game 3–0)"
check "Sioux Falls won the 2026 final 3–1" "$(q "select i.full_name||'/'||higher_seed_wins||'/'||lower_seed_wins from core.series x join core.team_season t on t.team_season_id=x.winner_team_season_id join core.franchise_identity i using(franchise_identity_id) where x.source_key like 'wpushl:series:2025:Clark Cup Final:%'")" "Sioux Falls Stampede/3/1"
check "published alignment populates 356 conference and 147 division entries" "$(q "select count(conference_id)||'/'||count(division_id) from core.team_season join core.season using(season_id) where league_code='ushl'")" 356/147
check "the alternate Team USA spelling matches its 2010–11 conference" "$(q "select c.name from core.team_season t join core.season s using(season_id) join core.conference c using(conference_id) join core.franchise f using(franchise_id) where s.league_code='ushl' and s.start_year=2010 and f.source_key='ushl:NTDP'")" "Eastern Conference"

ids() {
  q "select md5(string_agg(row, ',' order by row)) from (
      select to_jsonb(t)::text as row from core.team_season t join core.season s using(season_id) where s.league_code='ushl'
      union all select to_jsonb(w)::text from core.award_winner w where source_key like 'wpushl:%'
      union all select to_jsonb(x)::text from core.series x where source_key like 'wpushl:%'
      union all select to_jsonb(x)::text from core.standing x where source_key like 'wpushl:%'
      union all select to_jsonb(i)::text from core.franchise_identity i join core.franchise f using(franchise_id)
                where f.source_key like 'ushl:%' or f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')
      union all select to_jsonb(v)::text from core.franchise_venue v join core.franchise f using(franchise_id)
                where f.source_key like 'ushl:%' or f.source_key in ('ahl:MILADMIRALS','ihl:DESMOINES')
  ) rows"
}
before="$(ids)"
clubs
competition
check "club, venue, standings, series and winner rows are identical on rerun" "$(ids)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('ohl','hockey'),
   ('whl','hockey'),('memorial','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
step 183_season_notes
step 196_title_not_awarded
check "2019–20 has a no-title record" "$(q "select award from core.title_not_awarded where league_code='ushl' and start_year=2019")" "Clark Cup"
check "both pandemic seasons have season notes" "$(q "select count(*) from core.season_note n join core.season s using(season_id) where s.league_code='ushl' and s.start_year in (2019,2020)")" 2
q "refresh materialized view concurrently api.season_summary;" >/dev/null
check "anon can read the latest champion" "$(q "set role anon; select champion from api.season_summary where league='ushl' and year=2025")" "Sioux Falls Stampede"
for file in db/checks/{040,051,053,093}_*.sql; do
  check "$(basename "$file" .sql)" "$(psql_ < "$file")" ""
done
check "only the three partial NTDP schedules lack alignment" "$(psql_ < db/checks/052_alignment_missing.sql | cut -d'|' -f2-5 | sort)" "$(printf '%s\n' 'ushl|1997|t|t' 'ushl|2000|t|t' 'ushl|2001|t|t')"
printf '%s USHL scratch checks passed\n' "$passed"
