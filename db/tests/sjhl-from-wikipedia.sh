#!/bin/bash
# Replay the SJHL builds on a disposable Postgres, optionally with the full archived source.
set -euo pipefail
cd "$(dirname "$0")/../.."
PORT="${SCRATCH_PORT:-7744}"
NAME="${SCRATCH_NAME:-spx-scratch-sjhl-test}"
case "$PORT" in 7744|7745) ;; *) echo "Use scratch port 7744 or 7745" >&2; exit 1;; esac
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:5432" postgres:17-alpine >/dev/null
trap 'docker rm -f "$NAME" >/dev/null' EXIT
for _ in $(seq 1 60); do
  if docker exec "$NAME" pg_isready -h 127.0.0.1 -p 5432 -U postgres -d spx_stats >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$NAME" mkdir -p /work/db
docker cp db/build "$NAME:/work/db/build"
docker cp db/seed "$NAME:/work/db/seed"
psql_() { docker exec -i -w /work "$NAME" psql -X -q -t -A -U postgres -d spx_stats -v ON_ERROR_STOP=1 "$@"; }
q() { psql_ -c "$1"; }
step() { psql_ -f "db/build/$1.sql" >/dev/null; }
check() {
  if [ "$2" != "$3" ]; then printf 'FAIL %s: got %s, expected %s\n' "$1" "$2" "$3" >&2; exit 1; fi
  printf 'ok   %s\n' "$1"
}
q "create role anon nologin; create role authenticated nologin; create role ingest_writer nologin; create role service_role nologin;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;" >/dev/null
for file in db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue ;; esac
  if ! psql_ -1 < "$file" >/dev/null; then echo "Migration failed: $file" >&2; exit 1; fi
done

# Seed the major junior eras before loading the SJHL intervals between them.
q "insert into legacy_wikipedia_hockey_minor.season (league, season, page_title, teams, fetched_on)
     select 'whl', y, 'fixture', 1, '2026-12-07' from unnest(array[1966,1970,1982]) y;
   insert into legacy_wikipedia_hockey_minor.team_season (league, season, team_name) values
     ('whl',1966,'Regina Pats'),('whl',1970,'Regina Pats'),('whl',1982,'Prince Albert Raiders');" >/dev/null
step 251_whl_clubs
if [ "$#" -eq 0 ]; then
  q "insert into legacy_wikipedia_hockey_minor.season (league, season, page_title, teams, fetched_on)
       select 'sjhl', y, 'fixture', 0, '2026-12-07' from generate_series(1968,2026) y;" >/dev/null
else
  for file in "$@"; do psql_ < "$file" >/dev/null; done
  check 'archived source bytes match their stored hashes' "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
fi
if [ "$#" -gt 0 ]; then
  # Replay the shape of the preceding Cup load. Regina starts as a Cup-only club.
  q "insert into legacy_wikipedia_hockey_minor.season (league, season, page_title, teams, fetched_on, champion)
       values ('memorial',1968,'1969 Memorial Cup',2,'2026-12-07','Montreal Junior Canadiens');
     insert into legacy_wikipedia_hockey_minor.team_season (league, season, team_name, link_title)
       values ('memorial',1968,'Regina Pats','Regina Pats'),('memorial',1968,'Montreal Junior Canadiens','Montreal Junior Canadiens');
     insert into legacy_wikipedia_hockey_minor.series (league, season, round_name, round_no, winner, loser, winner_wins, loser_wins, src)
       values ('memorial',1968,'Final',6,'Montreal Junior Canadiens','Regina Pats',4,0,'fixture');" >/dev/null
  step 250_memorial_cup
  memorial_id="$(q "select t.team_season_id from core.team_season t join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id) where s.league_code='memorial' and i.full_name='Regina Pats'")"
  q "insert into ref.league (league_code,sport_code,country_code) values ('centennial','hockey','CA');
     insert into core.season (league_code,start_year,end_year,label) values ('centennial',2002,2003,'2003');
     insert into core.franchise (sport_code,source_id,source_key)
       select 'hockey',source_id,'wpcentennial:club:humboldt broncos' from meta.source where code='wikipedia';
     insert into core.franchise_identity (franchise_id,valid_during,location,nickname,full_name,country_code)
       select franchise_id,'[2002-07-01,2003-07-01)', 'Humboldt','Broncos','Humboldt Broncos','CA'
       from core.franchise where source_key='wpcentennial:club:humboldt broncos';
     insert into core.team_season (franchise_id,season_id,franchise_identity_id)
       select f.franchise_id,s.season_id,i.franchise_identity_id from core.franchise f join core.franchise_identity i using (franchise_id)
       cross join core.season s where f.source_key='wpcentennial:club:humboldt broncos' and s.league_code='centennial';" >/dev/null
  centennial_id="$(q "select t.team_season_id from core.team_season t join core.season s using (season_id) where s.league_code='centennial'")"
fi
step 400_sjhl_clubs
step 401_sjhl_home_arenas
check '59 seasons and 21 club lineages' "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) from core.season s join core.team_season t using (season_id) where s.league_code='sjhl'")" 59/21
check '1969 SJHL Regina Pats retain their WHL franchise' "$(q "select count(distinct t.franchise_id) from core.team_season t join core.franchise_identity i using (franchise_identity_id) join core.season s using (season_id) where i.full_name='Regina Pats' and s.league_code in ('whl','sjhl')")" 1
check 'the Hounds and Warman share a franchise' "$(q "select count(distinct franchise_id) || '/' || count(distinct full_name) from core.franchise_identity where full_name in ('Notre Dame Hounds','Warman Wolverines')")" 1/2
check 'the 2025 Warman era has the published home' "$(q "select n.name from core.team_season t join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id) join core.venue_name n on n.venue_id=t.home_venue_id and n.valid_during @> date '2025-11-15' where s.start_year=2025 and s.league_code='sjhl' and i.full_name='Warman Wolverines'")" 'Warman Home Centre Communiplex'
check 'a rename preserves the Weyburn arena ID' "$(q "select count(distinct t.home_venue_id) from core.team_season t join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id) where s.league_code='sjhl' and i.full_name='Weyburn Red Wings' and s.start_year in (1998,2008,2025,2026)")" 1
snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot)"
step 400_sjhl_clubs
step 401_sjhl_home_arenas
check 'club and venue rebuild preserves IDs and values' "$(snapshot)" "$before"
if [ "$#" -eq 0 ]; then exit 0; fi
step 402_sjhl_standings_playoffs
step 178_alignment
q "select (select count(*) from core.standing where source_key like 'wpsjhl:%') as standings,
          (select count(*) from core.series where source_key like 'wpsjhl:%') as series,
          (select count(*) from core.award_winner where source_key like 'wpsjhl:champion:%') as champions,
          (select count(*) from core.award_winner where source_key like 'wpsjhl:regular:%') as regular_season_champions,
          (select count(*) from core.team_season join core.season using (season_id) where league_code='sjhl' and home_venue_id is not null) as arenas;"
check 'current season has no standing snapshot when Wikipedia has no table' "$(q "select count(*) from core.standing where source_key like 'wpsjhl:standing:2026:%'")" 0
check '2026 Canterra Seeds Cup: Flin Flon 4–0 Yorkton' "$(q "select i.full_name || '/' || r.higher_seed_wins || '/' || r.lower_seed_wins from core.series r join core.team_season t on t.team_season_id=r.winner_team_season_id join core.franchise_identity i using (franchise_identity_id) where r.source_key like 'wpsjhl:series:2025:%' and r.round_number=4")" 'Flin Flon Bombers/4/0'
check '2019–20 has three unfinished playoff series' "$(q "select count(*) from core.series where source_key like 'wpsjhl:series:2019:%' and winner_team_season_id is null")" 3
check '2019–20 Nipawin is in the printed Nutrien Division' "$(q "select d.name from core.team_season t join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id) join core.division d using (division_id) where s.league_code='sjhl' and s.start_year=2019 and i.full_name='Nipawin Hawks'")" 'Nutrien Division'
check 'the 2001 Royal Bank Cup semifinal stays outside the SJHL playoffs' "$(q "select count(*) from core.series where source_key='wpsjhl:series:2000:sjhl:FLINFLON:whl:WEYBURN'")" 0
check 'published standings have balanced game decisions' "$(psql_ < db/checks/040_standings_games_played.sql)" ''
competition_snapshot() {
  q "select md5(string_agg(s::text, ',' order by s.team_season_id, s.as_of)) from core.standing s;
     select md5(string_agg(s::text, ',' order by s.series_id)) from core.series s;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;"
}
before="$(competition_snapshot)"
step 402_sjhl_standings_playoffs
check 'standings and playoffs replay preserves IDs and values' "$(competition_snapshot)" "$before"
step 250_memorial_cup
step 403_sjhl_national_cups
check 'the 1969 Memorial Cup team season keeps its ID on the Regina Pats franchise' "$(q "select t.team_season_id from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id) where s.league_code='memorial' and s.start_year=1968 and f.source_key='whl:REGINA'")" "$memorial_id"
check 'the historical Humboldt Centennial Cup team season keeps its ID' "$(q "select t.team_season_id from core.team_season t join core.season s using (season_id) join core.franchise f using (franchise_id) where s.league_code='centennial' and s.start_year=2002 and f.source_key='sjhl:HUMBOLDT'")" "$centennial_id"
check '41 national-field entries and five separately labelled playdowns' "$(q "select count(*) filter (where label='SJHL') || '/' || count(*) filter (where label='SJHL (regional playdown)') from core.team_season_affiliation where parent_league_code='sjhl'")" '41/5'
check 'ten SJHL national championships on the participating franchise' "$(q "select count(*) from core.award_winner w join core.team_season t using (team_season_id) join core.team_season_affiliation a using (team_season_id) where a.parent_league_code='sjhl' and w.source_key like 'wpsjhl:national-champion:%'")" 10
check '1988 Centennial Cup winner is the Notre Dame Hounds' "$(q "select winner_name from core.award_winner where source_key='wpsjhl:national-champion:1988'")" 'Notre Dame Hounds'
check '2022 hosts Estevan and their SJHL runner-up both entered' "$(q "select string_agg(i.full_name, '/' order by i.full_name) from core.team_season t join core.season s using (season_id) join core.franchise_identity i using (franchise_identity_id) join core.team_season_affiliation a using (team_season_id) where s.league_code='centennial' and s.start_year=2021 and a.parent_league_code='sjhl'")" 'Estevan Bruins/Flin Flon Bombers'
before="$(snapshot)$(competition_snapshot)"
step 250_memorial_cup
step 403_sjhl_national_cups
check 'national replay preserves team seasons, series and awards' "$(snapshot)$(competition_snapshot)" "$before"

q "insert into ref.sport(sport_code,name) values ('baseball','Baseball'),('football','Football') on conflict do nothing;
   insert into ref.league(league_code,sport_code) values ('nhl','hockey'),('ahl','hockey'),('echl','hockey'),('ohl','hockey'),('mlb','baseball'),('cfl','football') on conflict do nothing;" >/dev/null
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 178_alignment 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded \
  198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q "select api.refresh()" >/dev/null
for id in 040 051 052 053 093 104; do
  check "data check $id" "$(psql_ < db/checks/"$id"_*.sql)" ''
done
check 'historical league names are dated across all four eras' "$(q "select string_agg(short_name, '/' order by lower(valid_during)) from ref.league_name where league_code='sjhl'")" 'SAJHL/SJHL/SAJHL/SJHL'
check 'anon sees the 2026 SJHL winner' "$(q "set role anon; select champion from api.season_summary where year=2025 and league='sjhl'")" 'Flin Flon Bombers'
check 'anon sees two SJHL title gaps' "$(q "set role anon; select count(*) from api.title_not_awarded where league='sjhl'")" 2
check 'anon sees the 2024 national finalist as an SJHL entry' "$(q "set role anon; select team from api.team_season_affiliation where year=2023 and league='centennial' and parent_league='sjhl'")" 'Melfort Mustangs'
