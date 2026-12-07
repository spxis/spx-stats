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
fi
step 400_sjhl_clubs
step 401_sjhl_home_arenas
check '59 seasons and 21 club lineages' "$(q "select count(distinct s.season_id) || '/' || count(distinct t.franchise_id) from core.season s join core.team_season t using (season_id) where s.league_code='sjhl'")" 59/21
check '1969 SJHL Regina Pats retain their WHL franchise' "$(q "select count(distinct t.franchise_id) from core.team_season t join core.franchise_identity i using (franchise_identity_id) where i.full_name='Regina Pats'")" 1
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
