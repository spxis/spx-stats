#!/bin/bash
# Replay CCHL builds on a disposable Postgres; use only a lane-assigned port.
set -euo pipefail
RAW="$(cd "${1:?pass the cached Wikipedia source directory}" && pwd)"
ARCHIVE="${2:?pass the SQL produced by scripts/archive_raw.py}"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-cchl-test}"
PORT="${SCRATCH_PORT:-7748}"
case "$PORT" in 7748|7749) ;; *) echo "use port 7748 or 7749" >&2; exit 1;; esac
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:5432" postgres:17-alpine >/dev/null
LOAD="$(mktemp "$PWD/.cchl-load.XXXXXX")"
trap 'docker rm -f "$NAME" >/dev/null; rm -f "$LOAD"' EXIT
for _ in $(seq 1 60); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null
docker exec "$NAME" mkdir -p /work/db
docker cp db/seed "$NAME:/work/db/"
docker cp db/build "$NAME:/work/db/"
psql_() { docker exec -i -w /work "$NAME" psql -X -q -t -A -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
step() { psql_ -f "db/build/$1.sql" >/dev/null; }
q() { psql_ -c "$1"; }
passed=0
check() {
  if [[ "$2" != "$3" ]]; then
    printf 'FAIL %s: got %s, expected %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  printf 'ok   %s\n' "$1"
  passed=$((passed + 1))
}

q "create role anon nologin; create role authenticated nologin; create role ingest_writer nologin; create role service_role nologin;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;" >/dev/null
for file in db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  psql_ -1 < "$file" >/dev/null
done

# Simulate a QMJHL club with a different local source key and an OHL club under its established key.
q "insert into ref.sport (sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into ref.country (country_code,name) values ('CA','Canada') on conflict do nothing;
   insert into ref.league (league_code,sport_code,country_code) values ('qmjhl','hockey','CA') on conflict do nothing;
   insert into meta.source (code,name,kind) values ('wikipedia','Wikipedia','website'),('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise (sport_code,source_id,source_key)
     select 'hockey',source_id,k from meta.source cross join (values ('fixture:GATINEAU'),('ohl:SARNIA')) keys(k) where code='wikipedia';
   insert into core.external_id (entity_kind,entity_id,source_id,external_key)
     select 'franchise',franchise_id,s.source_id,case source_key when 'ohl:SARNIA' then 'Q164188' else 'Q1194342' end
     from core.franchise cross join meta.source s where code='wikidata';
   insert into core.franchise_league (franchise_id,league_code,valid_during)
     select franchise_id,'qmjhl',daterange(case source_key when 'ohl:SARNIA' then date '1969-07-01' else date '1973-07-01' end,null)
     from core.franchise;" >/dev/null

psql_ < "$ARCHIVE" >/dev/null
check "raw archive rows and SHA-256" "$(q "select count(*) || '/' || count(*) filter (where sha256 <> encode(sha256(data), 'hex')) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')/0"
export HOCKEY_MINOR_CACHE="$RAW" HOCKEY_MINOR_OFFLINE=1
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
python3 -I scripts/hockey_minor/season.py cchl --sql-out "$LOAD" >/dev/null
psql_ < "$LOAD"
python3 -I scripts/hockey_minor/season.py cchl-national --sql-out "$LOAD" >/dev/null
psql_ < "$LOAD"

# An earlier Memorial replay used a Cup-only key for Hull. Keep its team-season ID.
q "insert into ref.league (league_code,sport_code,country_code) values ('memorial','hockey','CA');
   insert into core.season (league_code,start_year,end_year,label) values ('memorial',1968,1969,'1969');
   insert into core.franchise (sport_code,source_id,source_key)
     select 'hockey',source_id,'wpmemorial:club:gatineau olympiques' from meta.source where code='wikipedia';
   insert into core.team_season (franchise_id,season_id,source_id)
     select f.franchise_id,s.season_id,f.source_id from core.franchise f cross join core.season s
     where f.source_key='wpmemorial:club:gatineau olympiques' and s.league_code='memorial';" >/dev/null
cup_hull_id="$(q "select team_season_id from core.team_season t join core.franchise f using(franchise_id) where f.source_key='wpmemorial:club:gatineau olympiques'")"

build_clubs() {
  step 460_cchl_clubs
  step 461_cchl_home_arenas
  step 462_cchl_standings_playoffs
  step 463_cchl_national_cups
}
build_clubs
check "66 seasons include the unplayed 2020–21 season" "$(q "select count(*) from core.season where league_code='cchl'")" 66
check "1968–69 Hull Castors reused the later Gatineau franchise" "$(q "select f.source_key from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='cchl' and s.start_year=1968 and i.full_name='Hull Castors'")" fixture:GATINEAU
check "the Cornwall Royals reuse the existing franchise" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='cchl' and f.source_key='ohl:SARNIA'")" 8
check "the 1979 and 2026 Pembroke Royals are separate clubs, with one sourced arena" "$(q "select count(distinct t.franchise_id) || '/' || count(distinct t.home_venue_id) from core.team_season t join core.franchise_identity i using(franchise_identity_id) where i.full_name='Pembroke Royals'")" 2/1
check "the two Rockland Nationals are different franchises" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Rockland Nationals'")" 2
check "Kanata and Renfrew share a franchise" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name in ('Kanata Lasers','Renfrew Wolves')")" 1
check "the Colts return to the Cornwall Civic Complex" "$(q "select string_agg(n.name, '/' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id join core.venue_name n on n.venue_id=t.home_venue_id where f.source_key='cchl:CORNWALL' and s.start_year in (1996,1997,2007)")" "Cornwall Civic Complex/Si Miller Arena/Cornwall Civic Complex"
check "589 club seasons and 496 standings" "$(q "select (select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='cchl') || '/' || (select count(*) from core.standing where source_key like 'wpcchl:standing:%')")" 589/496
check "202 series and 63 playoff champions, with 46 regular-season champions" "$(q "select (select count(*) from core.series where source_key like 'wpcchl:series:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpcchl:champion:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpcchl:regular:%')")" 202/63/46
check "37 Centennial entries and five Memorial playdowns" "$(q "select count(*) filter (where s.league_code='centennial') || '/' || count(*) filter (where s.league_code='memorial') from core.team_season t join core.season s using(season_id) join core.team_season_affiliation a using(team_season_id) where a.parent_league_code='cchl'")" 37/5
check "the old Hull Memorial Cup entry retains its ID" "$(q "select f.source_key from core.team_season t join core.franchise f using(franchise_id) where t.team_season_id=$cup_hull_id")" fixture:GATINEAU
check "the original Rockland Nationals won in 1976 and Pembroke won in 2011" "$(q "select string_agg(f.source_key, '/' order by s.start_year) from core.award_winner w join core.season s using(season_id) join core.team_season t using(team_season_id) join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='centennial'")" "cchl:ROCKLAND_1973/cchl:PEMBROKE"
check "2017 regional finalist Carleton Place did not play at nationals" "$(q "select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='centennial' and s.start_year=2016")" 0
check "Rockland finished 52–3 with 104 points" "$(q "select wins || '/' || losses || '/' || points || '/' || league_rank from core.standing where source_key='wpcchl:standing:2025:cchl:ROCKLAND'")" 52/3/104/1
check "Rockland swept the 2026 Bogart Cup final" "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series r join core.season s using(season_id) where s.league_code='cchl' and s.start_year=2025 and r.round_label='Bogart Cup Final'")" 4/0
check "the cancelled 2020 playoffs retain the one game won and no series winner" "$(q "select higher_seed_wins || '/' || lower_seed_wins || '/' || (winner_team_season_id is null) from core.series where source_key like 'wpcchl:series:2019:cancelled:%'")" 1/0/true
check "2015 qualifiers stay separate from the quarterfinals" "$(q "select count(*) filter (where round_number=1) || '/' || count(*) filter (where round_number=2) from core.series r join core.season s using(season_id) where s.league_code='cchl' and s.start_year=2014")" 2/4
step 178_alignment
check "published Robinson Division placed" "$(q "select d.name from core.team_season t join core.season s using(season_id) join core.division d using(division_id) join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='cchl' and s.start_year=2016 and f.source_key='cchl:CARLETON'")" "Robinson Division"
check "alignment check" "$(psql_ < db/checks/052_alignment_missing.sql)" ""
snapshot() {
  for spec in 'core.franchise franchise_id' 'core.franchise_identity franchise_identity_id' 'core.team_season team_season_id' \
    'core.standing team_season_id,as_of' 'core.team_season_affiliation team_season_id,position' 'core.series series_id' 'core.award_winner award_winner_id' \
    'core.franchise_league franchise_id,valid_during' 'core.franchise_venue franchise_id,valid_during' 'core.venue venue_id'; do
    q "select md5(string_agg(t::text, ',' order by ${spec#* })) from ${spec%% *} t;"
  done
}
before="$(snapshot)"
build_clubs
check "clubs, arenas, standings, series and awards keep IDs on rerun" "$(snapshot)" "$before"
check "row ID drift" "$(psql_ < db/checks/093_row_id_drift.sql)" ""
q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),
   ('mlb','baseball'),('cfl','football'),('ohl','hockey'),('whl','hockey') on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 178_alignment 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded \
  198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q "select api.refresh()" >/dev/null
for id in 040 051 052 053 093 104; do
  for file in db/checks/"$id"_*.sql; do
    check "check $id" "$(psql_ < "$file")" ""
  done
done
check "anon sees the 2026 CCHL champion" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='cchl'")" "Rockland Nationals"
check "anon sees two cancelled championships" "$(q "set role anon; select count(*) from api.title_not_awarded where league='cchl'")" 2
q "select 'coverage: ' || count(distinct t.franchise_id) || ' clubs, ' || count(t.home_venue_id) || ' arena links'
   from core.team_season t join core.season s using(season_id) where s.league_code='cchl';"
echo "$passed CCHL checks passed"
