#!/bin/bash
# Replay archived English Wikipedia data on a disposable Postgres.
# Usage: bash db/tests/mjhl-from-wikipedia.sh <archive SQL> <MJHL load SQL> [<Centennial Cup load SQL>]
set -euo pipefail

ARCHIVE="${1:?pass archive SQL}"
LEAGUE="${2:?pass MJHL load SQL}"
NATIONAL="${3:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME=spx-scratch-mjhl-test
PORT=7748
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:$PORT" postgres:17-alpine -p "$PORT" >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
ready=0
for _ in $(seq 1 45); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p "$PORT" -U postgres -d spx_stats >/dev/null 2>&1; then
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
docker cp "$ROOT/db/seed" "$NAME:/work/db/"
psql_() { docker exec -i -w /work "$NAME" psql -X -qAt -p "$PORT" -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
step() { psql_ < "$ROOT/db/build/$1.sql" >/dev/null; }
q() { psql_ -c "$1"; }
check() {
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s: got %s, expected %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  printf 'ok   %s\n' "$1"
}
q 'create role anon; create role authenticated; create role ingest_writer; create role service_role;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;' >/dev/null
for file in "$ROOT"/db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done
psql_ < "$ARCHIVE"
check 'source records match the archive hashes' "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
psql_ < "$LEAGUE"

# An existing hockey franchise identified by Wikidata even under a different source key.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key) values ('hockey',(select source_id from meta.source where code='wikidata'),'Q898206');
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise',franchise_id,source_id,'Q898206' from core.franchise where source_key='Q898206';" >/dev/null

step 420_mjhl_clubs
step 421_mjhl_home_arenas
check '110 seasons, including the published 1918 final and the 2026–27 listing' "$(q "select count(*) from core.season where league_code='mjhl'")" 110
check 'Brandon Wheat Kings kept their existing franchise' "$(q "select count(*) from core.team_season t join core.franchise f using(franchise_id) join core.season s using(season_id) where s.league_code='mjhl' and s.start_year=1966 and f.source_key='Q898206'")" 1
check '1967–68 Selkirk is a provincial entrant only' "$(q "select count(*) from core.franchise_league m join core.franchise f using(franchise_id) where m.league_code='mjhl' and m.valid_during @> date '1967-11-15' and f.source_key='mjhl:SELKIRK'")" 0
check 'Winnipeg Saints and Virden Oil Capitals share one franchise' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name in ('Winnipeg Saints','Virden Oil Capitals')")" 1
check 'the 2025–26 Pistons have Southeast Event Centre' "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='mjhl' and s.start_year=2025 and f.source_key='mjhl:PISTONS'")" 'Southeast Event Centre'
check 'two Portage Terriers clubs preserve distinct franchises' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Portage Terriers'")" 2
check 'the pre-2025 Winnipeg Monarchs and the renamed Freeze were separate' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Winnipeg Monarchs'")" 3

step 422_mjhl_standings_playoffs
step 178_alignment
q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values
   ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('ohl','hockey'),('whl','hockey'),
   ('memorial','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
step 196_title_not_awarded
check 'both interrupted seasons have no Turnbull Cup winner' "$(q "select count(*) from core.title_not_awarded where league_code='mjhl'")" 2
check 'Brandon won 26 and scored 231 in the 1950–51 table' "$(q "select wins || '/' || points_for from core.standing where source_key='wpmjhl:standing:1950:whl:BRANDON'")" 26/231
check '2007–08 Selkirk won the regular season and was in the Addison Division' "$(q "select w.winner_name || '/' || d.name from core.award_winner w join core.team_season t using(team_season_id) join core.division d using(division_id) where w.source_key='wpmjhl:regular:2007:mjhl:SELKIRK'")" 'Selkirk Steelers/Addison Division'
check 'the 1972–73 points series retains its basis and no invented game-win totals' "$(q "select count(*) from core.series where source_key like 'wpmjhl:series:1972:%' and round_label like '%(points 9–7)' and higher_seed_wins is null and lower_seed_wins is null")" 1
check 'three of four 2020 matchups were unfinished' "$(q "select count(*) from core.series where source_key like 'wpmjhl:series:2019:%' and winner_team_season_id is null")" 3
check '2026 Turnbull Cup: Niverville swept Virden' "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key='wpmjhl:series:2025:mjhl:NIVERVILLE:mjhl:VIRDEN' and round_label='Turnbull Cup Final'")" 4/0
check 'data check 040' "$(psql_ < "$ROOT"/db/checks/040_*.sql)" ''

if [ -n "$NATIONAL" ]; then
  psql_ < "$NATIONAL"
  q "create schema replay;
     insert into ref.league (league_code,sport_code) values ('centennial','hockey');
     insert into core.season (league_code,start_year,end_year,label) values ('centennial',1972,1973,'1973');
     insert into core.franchise (sport_code,source_id,source_key)
       values ('hockey',(select source_id from meta.source where code='wikipedia'),'wpcentennial:club:portage terriers');
     insert into core.franchise_identity (franchise_id,valid_during,location,nickname,full_name,country_code,source_id)
       select franchise_id,daterange(date '1972-07-01',date '1973-07-01'),'','', 'Portage Terriers','CA',source_id
       from core.franchise where source_key='wpcentennial:club:portage terriers';
     insert into core.team_season(franchise_id,season_id,franchise_identity_id,source_id)
       select f.franchise_id,s.season_id,i.franchise_identity_id,f.source_id
       from core.franchise f join core.franchise_identity i using(franchise_id)
       cross join core.season s where f.source_key='wpcentennial:club:portage terriers'
         and s.league_code='centennial' and s.start_year=1972;
     create table replay.before as
       select t.team_season_id from core.team_season t join core.season s using(season_id) where s.league_code='centennial';" >/dev/null
  step 423_mjhl_centennial_cup
  check '19 national editions and 21 MJHL entries' "$(q "select count(distinct season_id) || '/' || count(*) from core.team_season join core.season using(season_id) where league_code='centennial'")" 19/21
  check '1973 national winners reused the existing tournament row and the active Portage franchise' "$(q "select f.source_key from core.team_season t join replay.before b using(team_season_id) join core.franchise f using(franchise_id)")" mjhl:PORTAGE
  check '1992 host St. James and finalist Winkler both appeared' "$(q "select string_agg(i.full_name, '/' order by i.full_name) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where s.start_year=1991 and s.league_code='centennial'")" 'St. James Canadians/Winkler Flyers'
  check 'Portage and Steinbach both entered in 2023' "$(q "select string_agg(i.full_name, '/' order by i.full_name) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where s.start_year=2022 and s.league_code='centennial'")" 'Portage Terriers/Steinbach Pistons'
  check 'four national titles, including Niverville in 2026' "$(q "select count(*) || '/' || max(winner_name) filter (where start_year=2025) from core.award_winner w join core.award a using(award_id) join core.season s using(season_id) where a.code='centennial_cup'")" '4/Niverville Nighthawks'
  check 'the cancelled 2020 tournament yielded no appearance' "$(q "select count(*) from core.season where league_code='centennial' and start_year=2019")" 0
fi

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;
     select md5(string_agg(s::text, ',' order by s.team_season_id,s.as_of)) from core.standing s;"
}
before="$(snapshot)"
step 420_mjhl_clubs
step 421_mjhl_home_arenas
step 422_mjhl_standings_playoffs
if [ -n "$NATIONAL" ]; then
  step 423_mjhl_centennial_cup
fi
check 'rerun preserves club seasons, identities, venues, standings, series and awards' "$(snapshot)" "$before"
q "select count(*) as seasons from core.season where league_code='mjhl';
   select count(distinct t.franchise_id) as clubs, count(*) as club_seasons, count(home_venue_id) as home_arenas
   from core.team_season t join core.season s using(season_id) where s.league_code='mjhl';
   select count(*) as club_items from core.external_id x join meta.source r using(source_id)
   where r.code='wikidata' and x.entity_kind='franchise';
   select count(*) as standings from core.standing where source_key like 'wpmjhl:standing:%';
   select count(*) as series, count(*) filter (where higher_seed_wins is null) as without_win_total from core.series where source_key like 'wpmjhl:series:%';
   select count(*) as regular_champions from core.award_winner where source_key like 'wpmjhl:regular:%';
   select count(*) as playoff_champions from core.award_winner where source_key like 'wpmjhl:champion:%';"
check 'data check 093' "$(psql_ < "$ROOT"/db/checks/093_*.sql)" ''
check 'published MJHL divisions were assigned' "$(psql_ < "$ROOT"/db/checks/052_*.sql)" ''
check 'data check 051' "$(psql_ < "$ROOT"/db/checks/051_*.sql)" ''
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index \
  198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q 'select api.refresh();' >/dev/null
check 'anon can read the 2026 MJHL championship winner' "$(q "set role anon; select count(*) from api.awards where league='mjhl' and year=2025")" 1
