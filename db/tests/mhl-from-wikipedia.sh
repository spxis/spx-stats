#!/bin/bash
# Replay archived English Wikipedia data on a disposable Postgres.
# Usage: SCRATCH_PORT=7744 bash db/tests/mhl-from-wikipedia.sh ARCHIVE LEAGUE NATIONAL
set -euo pipefail

ARCHIVE="${1:?pass archive SQL}"
LEAGUE="${2:?pass MHL load SQL}"
NATIONAL="${3:?pass Centennial Cup load SQL}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME="${SCRATCH_NAME:-spx-scratch-mhl-test}"
PORT="${SCRATCH_PORT:?set SCRATCH_PORT to an assigned scratch port}"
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

# A previously catalogued franchise may be keyed by an item for one of its eras.
q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
   insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
   insert into core.franchise(sport_code,source_id,source_key) values ('hockey',(select source_id from meta.source where code='wikidata'),'Q17163986');
   insert into core.external_id(entity_kind,entity_id,source_id,external_key)
   select 'franchise',franchise_id,source_id,'Q17163986' from core.franchise where source_key='Q17163986';" >/dev/null

step 480_mhl_clubs
step 481_mhl_home_arenas
check '60 league seasons from 1967–68 through 2026–27' "$(q "select count(*) from core.season where league_code='mhl'")" 60
check 'league levels change in 1977–78' "$(q "select string_agg(notes, '/' order by start_year) from core.season where league_code='mhl' and start_year between 1976 and 1977")" 'Junior B/Tier II Junior A'
check 'the two Truro Bearcats franchises remain separate' "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Truro Bearcats'")" 2
check 'Woodstock and Grand Falls share the existing Wikidata franchise' "$(q "select string_agg(i.full_name, '/' order by lower(i.valid_during)) from core.franchise_identity i join core.franchise f using(franchise_id) where f.source_key='Q17163986'")" 'Woodstock Slammers/Grand Falls Rapids'
check 'Truro used Rath Eastlink in 2025–26' "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='mhl' and s.start_year=2025 and f.source_key='mhl:TRURO'")" 'Rath Eastlink Community Centre'

step 482_mhl_standings_playoffs
step 178_alignment
step 183_season_notes
step 196_title_not_awarded
check 'two cancelled league championships' "$(q "select count(*) from core.title_not_awarded where league_code='mhl'")" 2
check 'Truro won the 2026 Metalfab final 4–1' "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key='wpmhl:series:2025:mhl:EDMUNDSTON:mhl:TRURO' and round_label='Metalfab MHL Cup Final'")" 4/1
check 'Chaleur beat Grand Falls 4–1 in 2026' "$(q "select higher_seed_wins || '/' || lower_seed_wins from core.series where source_key='wpmhl:series:2025:mhl:CHALEUR:mhl:RAPIDS' and round_label='Metalfab MHL Cup Quarterfinal'")" 4/1
check '2007 Kent Cup winner was Truro even in the second column' "$(q "select w.winner_name || '/' || n.name from core.award_winner w join core.award_name n using(award_id) join core.season s using(season_id) where w.source_key='wpmhl:champion:2006' and n.seasons @> s.start_year::int")" 'Truro Bearcats/Kent Cup'
check '2021 North Division played a final but no league final' "$(q "select count(*) filter (where round_number=5) || '/' || count(*) filter (where round_number=6) from core.series where source_key like 'wpmhl:series:2020:%'")" 1/0
check '2024–25 Edmundston won 44 games including 5 overtime and 2 shootout wins' "$(q "select wins || '/' || overtime_wins || '/' || shootout_wins from core.standing where source_key='wpmhl:standing:2024:mhl:EDMUNDSTON'")" 44/5/2
check '2021–22 Summerside clinched first and played in Eastlink North' "$(q "select w.winner_name || '/' || d.name from core.award_winner w join core.team_season t using(team_season_id) join core.division d using(division_id) where w.source_key='wpmhl:regular:2021:mhl:SUMMERSIDE'")" 'Summerside Western Capitals/Eastlink North Division'
check '2026–27 has 12 club alignments and no standings' "$(q "select count(t.division_id) || '/' || count(st.team_season_id) from core.team_season t join core.season s using(season_id) left join core.standing st using(team_season_id) where s.league_code='mhl' and s.start_year=2026")" 12/0
check 'Summerside swept Dieppe and Miramichi in the 2009 Kent Cup playoffs' "$(q "select count(*) from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise f using(franchise_id) where r.source_key like 'wpmhl:series:2008:%' and r.higher_seed_wins=4 and r.lower_seed_wins=0 and f.source_key='mhl:SUMMERSIDE'")" 2
check 'data check 040' "$(psql_ < "$ROOT"/db/checks/040_*.sql)" ''
check 'data check 051' "$(psql_ < "$ROOT"/db/checks/051_*.sql)" ''
check 'data check 052' "$(psql_ < "$ROOT"/db/checks/052_*.sql)" ''

psql_ < "$NATIONAL"
q "create schema replay;
   insert into ref.league (league_code,sport_code) values ('centennial','hockey');
   insert into core.season (league_code,start_year,end_year,label) values
     ('centennial',1996,1997,'1997'),('centennial',2025,2026,'2026');
   insert into core.franchise (sport_code,source_id,source_key)
     values ('hockey',(select source_id from meta.source where code='wikipedia'),'wpcentennial:club:summerside western capitals');
   insert into core.franchise_identity (franchise_id,valid_during,location,nickname,full_name,country_code,source_id)
     select franchise_id,daterange(date '1996-07-01',date '1997-07-01'),'','', 'Summerside Western Capitals','CA',source_id
     from core.franchise where source_key='wpcentennial:club:summerside western capitals';
   insert into core.team_season(franchise_id,season_id,franchise_identity_id,source_id)
     select f.franchise_id,s.season_id,i.franchise_identity_id,f.source_id
     from core.franchise f join core.franchise_identity i using(franchise_id)
     cross join core.season s where f.source_key='wpcentennial:club:summerside western capitals'
       and s.league_code='centennial' and s.start_year=1996;
   create table replay.before as
     select t.team_season_id from core.team_season t join core.season s using(season_id) where league_code='centennial';" >/dev/null
step 483_mhl_centennial_cup
check '26 national editions and 30 MHL appearances' "$(q "select count(distinct t.season_id) || '/' || count(*) from core.team_season t join core.team_season_affiliation a using(team_season_id) where a.parent_league_code='mhl'")" 26/30
check 'the 1997 Summerside appearance preserves its existing national tournament ID' "$(q "select f.source_key from core.team_season t join replay.before b using(team_season_id) join core.franchise f using(franchise_id)")" mhl:SUMMERSIDE
check 'the 1997 and 2002 Royal Bank Cup winners' "$(q "select string_agg(winner_name,'/' order by s.start_year) from core.award_winner w join core.award a using(award_id) join core.season s using(season_id) where a.code='centennial_cup'")" 'Summerside Western Capitals/Halifax Oland Exports'
check 'Summerside counted as a national entrant only after joining the MHL' "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='centennial' and s.start_year<1991 and f.source_key='mhl:SUMMERSIDE'")" 0
check 'the 1983 national semifinal includes Halifax, but 1982 regional playdowns do not' "$(q "select string_agg(s.end_year::text,'/' order by s.end_year) from core.team_season t join core.season s using(season_id) join core.franchise f using(franchise_id) where s.league_code='centennial' and s.start_year in (1981,1982) and f.source_key='mhl:CRUSHERS'")" 1983
check '2026 host Summerside and league winner Truro both entered' "$(q "select string_agg(i.full_name,'/' order by i.full_name) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where s.league_code='centennial' and s.start_year=2025")" 'Summerside Western Capitals/Truro Bearcats'

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(s::text, ',' order by s.team_season_id,s.as_of)) from core.standing s;
     select md5(string_agg(a::text, ',' order by a.team_season_id,a.position)) from core.team_season_affiliation a;"
}
before="$(snapshot)"
step 480_mhl_clubs
step 481_mhl_home_arenas
step 482_mhl_standings_playoffs
step 483_mhl_centennial_cup
check 'rerun preserves clubs, arenas, standings, series and awards' "$(snapshot)" "$before"
q "select count(distinct t.franchise_id), count(*), count(t.home_venue_id)
   from core.team_season t join core.season s using(season_id) where s.league_code='mhl';"

q "select count(*) from core.standing where source_key like 'wpmhl:standing:%';
   select count(*), count(higher_seed_wins) from core.series where source_key like 'wpmhl:series:%';
   select count(*) from core.award_winner where source_key like 'wpmhl:regular:%';
   select count(*) from core.award_winner where source_key like 'wpmhl:champion:%';"
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  190_player_index 191_team_season_index 192_team_index 198_home_venue 199_game_venue \
  209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q 'select api.refresh();' >/dev/null
check 'data check 053 after API refresh' "$(psql_ < "$ROOT"/db/checks/053_*.sql)" ''
check 'data check 093' "$(psql_ < "$ROOT"/db/checks/093_*.sql)" ''
check 'anon can read the 2026 MHL championship winner' "$(q "set role anon; select count(*) from api.awards where league='mhl' and year=2025 and kind='championship'")" 1
