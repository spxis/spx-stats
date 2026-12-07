#!/bin/bash
# Replay with ARCHIVE.sql AJHL.sql CENTENNIAL.sql [BCHL.sql] on a disposable Postgres.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-ajhl-test}"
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
  case "$file" in */131_*|*/149_*|*/197_*) continue;; esac
  if ! psql_ -1 < "$file" >/dev/null; then
    echo "migration failed: $file" >&2
    exit 1
  fi
done

if [ "$#" -gt 3 ]; then
  psql_ < "$4"
  step 360_bchl_clubs
  step 361_bchl_home_arenas
  step 362_bchl_standings_playoffs
  step 363_bchl_national_cup
  step 221_row_id_map
  q "create schema replay;
     create table replay.cup_ids as
     select t.team_season_id, t.franchise_id from core.team_season t
     join core.season s using(season_id) where s.league_code='centennial';" >/dev/null
else
  # A club that arrives from an already loaded BCHL branch retains its franchise ID.
  q "insert into ref.sport(sport_code,name) values ('hockey','Ice hockey') on conflict do nothing;
     insert into meta.source(code,name,kind) values ('wikidata','Wikidata','website') on conflict do nothing;
     insert into core.franchise(sport_code,source_id,source_key)
     select 'hockey', source_id, 'bchl:BROOKS' from meta.source where code='wikidata';
     insert into core.external_id(entity_kind,entity_id,source_id,external_key)
     select 'franchise', franchise_id, meta.source.source_id, 'Q4974975' from core.franchise cross join meta.source
     where core.franchise.source_key='bchl:BROOKS' and meta.source.code='wikidata';" >/dev/null
fi

step 380_ajhl_clubs
step 381_ajhl_home_arenas
check "1963–64 has five charter clubs" "$(q "select count(*) from core.team_season join core.season using (season_id) where league_code='ajhl' and start_year=1963")" 5
check "original and renamed Calgary Cowboys were different clubs" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Calgary Cowboys'")" 2
check "Brooks reuses the BCHL franchise" "$(q "select count(*) from core.team_season join core.franchise using (franchise_id) join core.season using (season_id) where league_code='ajhl' and source_key='bchl:BROOKS'")" 24
check "Brooks left on February 1, 2024" "$(q "select upper(valid_during) from core.franchise_league join core.franchise f using(franchise_id) where league_code='ajhl' and f.source_key='bchl:BROOKS'")" 2024-02-01
check "AJHL clubs remained in the CJHL in 2024–25" "$(q "select count(*) from core.team_season_affiliation join core.team_season using(team_season_id) join core.season using(season_id) where league_code='ajhl' and start_year=2024 and parent_league_code='cjhl'")" 12
check "Calgary played at Henry Viney during the 2021–22 renovations" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.venue_name n on n.venue_id=t.home_venue_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='ajhl' and s.start_year=2021 and i.full_name='Calgary Canucks'")" "Henry Viney Arena"
check "Lloydminster moved to the Cenovus Energy Hub for 2025–26" "$(q "select n.name from core.team_season t join core.season s using(season_id) join core.venue_name n on n.venue_id=t.home_venue_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='ajhl' and s.start_year=2025 and i.full_name='Lloydminster Bobcats'")" "Cenovus Energy Hub"
check "up-to-date identity map" "$(psql_ < db/checks/093_row_id_drift.sql)" ""
if [ "$#" -gt 0 ]; then
  psql_ < "${1:?pass the archive SQL}"
  check "nine raw archive records" "$(q "select count(*) from legacy_files.raw_archive")" 9
  check "archived revision metadata and raw pages match their hashes" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
  psql_ < "${2:?pass the AJHL season load SQL}"
  step 382_ajhl_standings_playoffs
  step 178_alignment
  check "all parsed standings are attached to clubs" "$(q "select (select count(*) from legacy_wikipedia_hockey_minor.standing where league='ajhl') - (select count(*) from core.standing where source_key like 'wpajhl:standing:%')")" 0
  check "all parsed series are attached to clubs" "$(q "select (select count(*) from legacy_wikipedia_hockey_minor.series where league='ajhl') - (select count(*) from core.series where source_key like 'wpajhl:series:%')")" 0
  check "1964 Calgary Buffaloes won the inaugural final 3–1" "$(q "select round_label || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpajhl:series:1963:%'")" "AJHL Championship Final/3/1"
  check "2025 Calgary Canucks won the final 4–0" "$(q "select round_label || '/' || higher_seed_wins || '/' || lower_seed_wins from core.series where source_key like 'wpajhl:series:2024:%' and round_number=6")" "Inter Pipeline Cup Final/4/0"
  check "2025 Calgary won the regular-season title on a points tie" "$(q "select winner_name from core.award_winner where source_key like 'wpajhl:regular:2024:%'")" "Calgary Canucks"
  check "2025 Whitecourt won the North with 78 points" "$(q "select d.name || '/' || st.division_rank || '/' || st.points from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpajhl:standing:2024:ajhl:WOLVERINES'")" "North Division/1/78"
  check "No Calgary Cowboys regular standings in 1963–64" "$(q "select count(*) from core.standing where source_key like 'wpajhl:standing:1963:%'")" 0
  check "five opening-round series were played before the 2020 cancellation" "$(q "select count(*) from core.series where source_key like 'wpajhl:series:2019:%' and higher_seed_wins is not null and lower_seed_wins is not null")" 5
  check "every published division was assigned" "$(q "select count(*) from legacy_wikipedia_hockey_minor.standing w
     join core.season s on (s.league_code, s.start_year) = (w.league, w.season)
     join core.team_season t using(season_id) join core.franchise_identity i using(franchise_identity_id)
     left join core.division d using(division_id)
     where w.league='ajhl' and i.full_name=w.team and w.division<>'Overall' and d.name is distinct from w.division")" 0
  check "No standings duplicated from the Maple Leafs redirect" "$(q "select count(*) from core.standing where source_key like 'wpajhl:standing:%:ajhl:MAPLELEAFS'")" 0
  totals="$(psql_ < db/checks/040_standings_games_played.sql)"
  check "all standings reconcile when games played are known" "$totals" ""
  if [ "$#" -gt 2 ]; then
    psql_ < "$3"
    if [ "$#" -gt 3 ]; then step 363_bchl_national_cup; fi
    step 383_ajhl_centennial_cup
    check "24 national editions, 26 AJHL entrants and 12 national titles" "$(q "select count(distinct s.season_id) || '/' || count(*) || '/' || count(w.award_winner_id) from core.team_season t join core.season s using(season_id) join core.team_season_affiliation a on a.team_season_id=t.team_season_id and a.parent_league_code='ajhl' left join core.award_winner w on w.team_season_id=t.team_season_id and w.source_key like 'wpcentennial:champion:%' where league_code='centennial'")" 24/26/12
    check "Grande Prairie and host Calgary played the 2025 tournament" "$(q "select string_agg(i.full_name, '/' order by i.full_name) from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where league_code='centennial' and start_year=2024")" "Calgary Canucks/Grande Prairie Storm"
    check "1975 Spruce Grove Mets reuse the AJHL franchise" "$(q "select f.source_key from core.award_winner w join core.team_season t using(team_season_id) join core.franchise f using(franchise_id) where w.source_key='wpcentennial:champion:1974'")" "$(q "select f.source_key from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='ajhl' and s.start_year=1974 and i.full_name='Spruce Grove Mets'")"
    check "1997 national qualification excluded the regional runner-up" "$(q "select count(*) from core.season where league_code='centennial' and start_year=1996 and exists (select 1 from core.team_season t join core.team_season_affiliation a using(team_season_id) where t.season_id=core.season.season_id and a.parent_league_code='ajhl')")" 0
    if [ "$#" -gt 3 ]; then
      check "six national finalist rows retain their IDs when linked to AJHL franchises" "$(q "select count(*) from replay.cup_ids r join core.team_season t using(team_season_id) where r.franchise_id <> t.franchise_id")" 6
      check "BCHL and AJHL loads share each national entrant" "$(q "select count(*) from (select s.start_year,i.full_name from core.team_season t join core.season s using(season_id) join core.franchise_identity i using(franchise_identity_id) where s.league_code='centennial' group by 1,2 having count(*)>1) dup")" 0
      check "all five clubs share a franchise with dated memberships on either side of the transfer" "$(q "select count(*) from core.franchise_league a join core.franchise_league b using(franchise_id) where a.league_code='ajhl' and b.league_code='bchl' and upper(a.valid_during)=date '2024-02-01' and lower(b.valid_during)=date '2024-02-01'")" 5
    fi
    before="$(q "select md5(string_agg(t::text, ',' order by team_season_id)) from core.team_season t;
                 select md5(string_agg(t::text, ',' order by franchise_identity_id)) from core.franchise_identity t;
                 select md5(string_agg(t::text, ',' order by team_season_id, as_of)) from core.standing t;
                 select md5(string_agg(t::text, ',' order by series_id)) from core.series t;
                 select md5(string_agg(t::text, ',' order by award_winner_id)) from core.award_winner t;")"
    for build in 380_ajhl_clubs 381_ajhl_home_arenas 382_ajhl_standings_playoffs; do
      step "$build"
    done
    if [ "$#" -gt 3 ]; then step 363_bchl_national_cup; fi
    step 383_ajhl_centennial_cup
    check "league and national builds preserve the rows and IDs on rerun" "$(q "select md5(string_agg(t::text, ',' order by team_season_id)) from core.team_season t;
                 select md5(string_agg(t::text, ',' order by franchise_identity_id)) from core.franchise_identity t;
                 select md5(string_agg(t::text, ',' order by team_season_id, as_of)) from core.standing t;
                 select md5(string_agg(t::text, ',' order by series_id)) from core.series t;
                 select md5(string_agg(t::text, ',' order by award_winner_id)) from core.award_winner t;")" "$before"
    for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
      175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
      183_season_notes 190_player_index 191_team_season_index 192_team_index \
      196_title_not_awarded 198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
      step "$build"
    done
    q "select api.refresh()" >/dev/null
    for id in 051 052 053 093 104; do
      actual="$(psql_ < db/checks/"$id"_*.sql)"
      check "data check $id" "$actual" ""
    done
    check "anon reads both cancelled championships" "$(q "set role anon; select count(*) from api.title_not_awarded where league='ajhl'")" 2
    check "anon reads the 2025 national champion" "$(q "set role anon; select champion from api.season_summary where league='centennial' and year=2024")" "Calgary Canucks"
    q "select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='ajhl' and t.home_venue_id is not null;
       select count(*) from core.external_id x join meta.source m using(source_id) where m.code='wikidata' and x.entity_kind='franchise';
       select count(*) from core.series where source_key like 'wpajhl:series:%' and (higher_seed_wins is null or lower_seed_wins is null);"
  fi
  q "select (select count(*) from core.standing where source_key like 'wpajhl:standing:%'),
            (select count(*) from core.series where source_key like 'wpajhl:series:%'),
            (select count(*) from core.award_winner where source_key like 'wpajhl:champion:%'),
            (select count(*) from core.award_winner where source_key like 'wpajhl:regular:%');"
fi
q "select count(distinct s.season_id), count(distinct t.franchise_id), count(t.team_season_id)
   from core.season s left join core.team_season t using(season_id) where s.league_code='ajhl';"
echo "$passed AJHL checks passed"
