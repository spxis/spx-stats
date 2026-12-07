#!/bin/bash
# Replay CCHL builds on a disposable Postgres; use only a lane-assigned port.
set -euo pipefail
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
trap 'docker rm -f "$NAME" >/dev/null' EXIT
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

build_clubs() {
  step 460_cchl_clubs
  step 461_cchl_home_arenas
}
build_clubs
check "66 seasons include the unplayed 2020–21 season" "$(q "select count(*) from core.season where league_code='cchl'")" 66
check "1968–69 Hull Castors reused the later Gatineau franchise" "$(q "select f.source_key from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id join core.franchise_identity i using(franchise_identity_id) where s.league_code='cchl' and s.start_year=1968 and i.full_name='Hull Castors'")" fixture:GATINEAU
check "the Cornwall Royals reuse the existing franchise" "$(q "select count(*) from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id where s.league_code='cchl' and f.source_key='ohl:SARNIA'")" 8
check "the 1979 and 2026 Pembroke Royals are separate clubs, with one sourced arena" "$(q "select count(distinct t.franchise_id) || '/' || count(distinct t.home_venue_id) from core.team_season t join core.franchise_identity i using(franchise_identity_id) where i.full_name='Pembroke Royals'")" 2/1
check "the two Rockland Nationals are different franchises" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name='Rockland Nationals'")" 2
check "Kanata and Renfrew share a franchise" "$(q "select count(distinct franchise_id) from core.franchise_identity where full_name in ('Kanata Lasers','Renfrew Wolves')")" 1
check "the Colts return to the Cornwall Civic Complex" "$(q "select string_agg(n.name, '/' order by s.start_year) from core.team_season t join core.season s using(season_id) join core.franchise f on f.franchise_id=t.franchise_id join core.venue_name n on n.venue_id=t.home_venue_id where f.source_key='cchl:CORNWALL' and s.start_year in (1996,1997,2007)")" "Cornwall Civic Complex/Si Miller Arena/Cornwall Civic Complex"
snapshot() {
  for spec in 'core.franchise franchise_id' 'core.franchise_identity franchise_identity_id' 'core.team_season team_season_id' \
    'core.franchise_league franchise_id,valid_during' 'core.franchise_venue franchise_id,valid_during' 'core.venue venue_id'; do
    q "select md5(string_agg(t::text, ',' order by ${spec#* })) from ${spec%% *} t;"
  done
}
before="$(snapshot)"
build_clubs
check "clubs, eras, venues and team seasons keep IDs on rerun" "$(snapshot)" "$before"
check "row ID drift" "$(psql_ < db/checks/093_row_id_drift.sql)" ""
echo "$passed CCHL checks passed"
