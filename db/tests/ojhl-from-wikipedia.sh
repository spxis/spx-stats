#!/bin/bash
# Replay the archived Ontario junior sources on a disposable Postgres.
# Usage: SCRATCH_PORT=7744 bash db/tests/ojhl-from-wikipedia.sh RAW ARCHIVE
set -euo pipefail
RAW="$(cd "${1:?pass the source cache}" && pwd)"
ARCHIVE="$(cd "$(dirname "${2:?pass the archive SQL}")" && pwd)/$(basename "$2")"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
NAME="${SCRATCH_NAME:-spx-scratch-ojhl-test}"
PORT="${SCRATCH_PORT:-7744}"
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT is busy" >&2
  exit 1
fi
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=spx_stats \
  -p "127.0.0.1:$PORT:$PORT" postgres:17-alpine -p "$PORT" >/dev/null
TMP="$(mktemp -d)"
trap 'docker rm -f "$NAME" >/dev/null; rm -rf "$TMP"' EXIT
ready=0
for _ in $(seq 1 60); do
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

q "create role anon nologin; create role authenticated nologin; create role ingest_writer nologin; create role service_role nologin;
   create extension btree_gist; create extension pg_trgm; create extension unaccent;"
for file in db/migrations/*.sql; do
  case "$(basename "$file")" in 131_*|149_*|197_*) continue;; esac
  psql_ -1 -f "$file" >/dev/null
done
psql_ -f "$ARCHIVE"
check "every archived file matches its SHA-256" "$(q "select count(*) from legacy_files.raw_archive where sha256 <> encode(sha256(data), 'hex')")" 0
check "replay archived all source files" "$(q "select count(*) from legacy_files.raw_archive")" "$(find "$RAW" -type f | wc -l | tr -d ' ')"

export HOCKEY_MINOR_CACHE="$RAW" HOCKEY_MINOR_OFFLINE=1
export HOCKEY_MINOR_RUN_DATE="$(q "select min(saved_on) from legacy_files.raw_archive")"
for league in ojhl ojhlcchl; do
  python3 -I -B scripts/hockey_minor/season.py "$league" --sql-out "$TMP/$league.sql" > "$TMP/$league.log"
  psql_ -f "$TMP/$league.sql"
done

# An existing OHL club and an earlier national-only finalist simulate the
# rows that the Ontario and Centennial Cup lanes already introduced.
psql_ >/dev/null <<'SQL'
insert into meta.source (code, name, kind, licence)
values ('wikipedia', 'Wikipedia', 'website', 'CC BY-SA 4.0'), ('wikidata', 'Wikidata', 'website', 'CC0')
on conflict (code) do nothing;
insert into ref.sport (sport_code, name) values ('hockey', 'Ice hockey'), ('baseball','Baseball'), ('football','Football')
on conflict do nothing;
insert into ref.country (country_code, name) values ('CA','Canada') on conflict do nothing;
insert into ref.league (league_code, sport_code) values
  ('ohl','hockey'),('centennial','hockey'),('nhl','hockey'),('ahl','hockey'),('echl','hockey'),
  ('memorial','hockey'),('whl','hockey'),('mlb','baseball'),('cfl','football')
on conflict do nothing;
insert into core.franchise (sport_code, source_id, source_key)
select 'hockey', source_id, x.name from meta.source cross join (values ('ohl:BARRIECOLTS'), ('centennial:fixture:collingwood')) x(name)
where code = 'wikipedia';
insert into core.external_id (entity_kind, entity_id, source_id, external_key)
select 'franchise', franchise_id, s.source_id, 'Q652340'
from core.franchise f cross join lateral (select s.source_id from meta.source s where s.code = 'wikidata') s
where f.source_key = 'ohl:BARRIECOLTS';
insert into core.franchise_identity (franchise_id, valid_during, location, nickname, full_name, country_code, source_id)
select franchise_id, daterange('2023-07-01','2024-07-01'), 'Collingwood', 'Blues', 'Collingwood Blues', 'CA', source_id
from core.franchise where source_key = 'centennial:fixture:collingwood';
insert into core.season (league_code,start_year,end_year,label) values ('centennial',2023,2024,'2024');
insert into core.team_season (franchise_id, season_id, franchise_identity_id, source_id)
select i.franchise_id, s.season_id, i.franchise_identity_id, i.source_id
from core.franchise_identity i join core.franchise f using (franchise_id) cross join core.season s
where f.source_key = 'centennial:fixture:collingwood' and s.league_code = 'centennial';
create schema replay;
create table replay.cup_entry as select team_season_id from core.team_season;
SQL

builds() {
  for build in 440_ojhl_clubs 441_ojhl_home_arenas 442_ojhl_standings_playoffs 443_ojhl_centennial_cup; do
    step "$build"
  done
}

builds
step 178_alignment
check "72 main seasons and both branches of 2009–10" "$(q "select count(*) filter (where league_code='ojhl') || '/' || count(*) filter (where league_code='ojhlcchl') from core.season")" 72/1
check "65 franchise histories and 1,143 team seasons" "$(q "select count(distinct t.franchise_id) || '/' || count(*) from core.team_season t join core.season s using (season_id) where s.league_code in ('ojhl','ojhlcchl')")" 65/1143
check "Barrie at Barrie Arena in the 1992–93 CJAHL" "$(q "select f.source_key || '/' || n.name from core.team_season t join core.season s using (season_id) join core.franchise f using(franchise_id) join core.venue_name n on n.venue_id=t.home_venue_id where s.league_code='ojhl' and s.start_year=1992 and f.source_key='ohl:BARRIECOLTS'")" "ohl:BARRIECOLTS/Barrie Arena"
check "340 dated arena assignments" "$(q "select count(*) from core.team_season t join core.season s using(season_id) where s.league_code in ('ojhl','ojhlcchl') and t.home_venue_id is not null")" 340
check "Barrie finished the 1992–93 season 47–0–1 with 95 points" "$(q "select games_played || '/' || wins || '/' || losses || '/' || ties || '/' || points from core.standing where source_key='wpojhl:standing:ojhl:1992:ojhl:BARRIE'")" 48/47/0/1/95
check "Bramalea beat Milton twice in separate 1999 playoff series" "$(q "select string_agg(round_label || '/' || higher_seed_wins || '/' || lower_seed_wins, ',' order by round_number) from core.series where source_key like 'wpojhl:series:ojhl:1998:%:ojhl:BRAMALEA:ojhl:KING'")" "Division Final/4/2,Frank L. Buckland Trophy Final/4/2"
check "CCHL final, OJAHL final and joint Buckland Cup final have separate scores" "$(q "select string_agg(round_label || '/' || higher_seed_wins || '/' || lower_seed_wins, ',' order by round_label) from core.series r join core.season s using(season_id) where s.start_year=2009 and r.round_number>=7")" "Buckland Cup Final/4/2,CCHL Championship Final/4/2,OJAHL Championship Final/4/3"
check "the 2020 disputed Cobourg loss total is unset" "$(q "select higher_seed_wins || '/' || coalesce(lower_seed_wins::text,'unknown') from core.series where source_key like 'wpojhl:series:ojhl:2019:%:ojhl:COBOURG:ojhl:DUKES'")" 4/unknown
check "the 2019–20 Toronto Jr. Canadiens led the South Division" "$(q "select d.name || '/' || st.division_rank from core.standing st join core.team_season t using(team_season_id) join core.division d using(division_id) where st.source_key='wpojhl:standing:ojhl:2019:ojhl:CANADIENS'")" "South Division/1"
check "2021–22 regular-season champion is Toronto Jr. Canadiens" "$(q "select winner_name from core.award_winner w join core.award a using(award_id) join core.season s using(season_id) where a.code='ojhl_regular' and s.start_year=2021")" "Toronto Jr. Canadiens"
check "2026 Buckland final was Toronto Patriots 4–1 over Newmarket" "$(q "select r.higher_seed_wins || '/' || r.lower_seed_wins from core.series r where r.source_key='wpojhl:series:ojhl:2025:Frank L. Buckland Trophy Final:ojhl:CANADIENS:ojhl:PATRIOTS'")" 4/1
check "1,108 standings, 721 series and 138 league awards" "$(q "select (select count(*) from core.standing where source_key like 'wpojhl:%') || '/' || (select count(*) from core.series where source_key like 'wpojhl:%') || '/' || (select count(*) from core.award_winner where source_key like 'wpojhl:%')")" 1108/721/138
check "25 national appearances and four national champions" "$(q "select (select count(*) from core.team_season t join core.season s using(season_id) where s.league_code='centennial') || '/' || (select count(*) from core.award_winner w join core.award a using(award_id) where a.code='centennial_cup')")" 25/4
check "the 2024 national champion retains its original tournament team ID" "$(q "select count(*) from core.award_winner w join replay.cup_entry using(team_season_id) where w.winner_name='Collingwood Blues'")" 1
check "the 2017 host Cobourg won Canada's national championship" "$(q "select w.winner_name from core.award_winner w join core.season s using(season_id) where s.league_code='centennial' and s.end_year=2017")" "Cobourg Cougars"

snapshot() {
  q "select md5(string_agg(t::text, ',' order by t.team_season_id)) from core.team_season t;
     select md5(string_agg(i::text, ',' order by i.franchise_identity_id)) from core.franchise_identity i;
     select md5(string_agg(st::text, ',' order by st.team_season_id)) from core.standing st;
     select md5(string_agg(r::text, ',' order by r.series_id)) from core.series r;
     select md5(string_agg(w::text, ',' order by w.award_winner_id)) from core.award_winner w;
     select md5(string_agg(v::text, ',' order by v.venue_id)) from core.venue v;"
}
before="$(snapshot)"
builds
check "rerun keeps rows and IDs" "$(snapshot)" "$before"

for id in 040 051 093 104; do
  check "data check $id" "$(psql_ -f db/checks/"$id"_*.sql)" ""
done
# Missing groups are allowed where no alignment was published for the club.
without_alignment="$(psql_ -f db/checks/052_*.sql)"
check "only the two partial-season imports have missing published group coverage" \
  "$(printf '%s\n' "$without_alignment" | cut -d'|' -f2,3 | sort -u)" $'ojhl|2019\nojhl|2022'
for build in 165_champions_from_games 166_nfl_champions_from_wikipedia 172_champion_franchises \
  175_team_brand 175_team_logo_extra 175_team_logo_fit 175_team_logo_join 179_abbreviations \
  183_season_notes 190_player_index 191_team_season_index 192_team_index 196_title_not_awarded \
  198_home_venue 199_game_venue 209_venue_game_summary 221_row_id_map; do
  step "$build"
done
q "select api.refresh()" >/dev/null
check "season summary agrees with the build" "$(psql_ -f db/checks/053_*.sql)" ""
check "anon sees the 2026 championship" "$(q "set role anon; select champion from api.season_summary where year=2025 and league='ojhl'")" "Toronto Patriots"
check "anon sees both title gaps" "$(q "set role anon; select count(*) from api.title_not_awarded where league='ojhl'")" 2
echo "$passed OJHL checks passed"
