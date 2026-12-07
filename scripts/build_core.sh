#!/usr/bin/env bash
# Rebuild core from the legacy schemas, every step in order (db/build/*.sql).
# Usage: scripts/build_core.sh [psql connection args]; default the local working copy.
set -euo pipefail
D=$(cd "$(dirname "$0")/.." && pwd)
cd "$D"
if [ $# -eq 0 ]; then set -- -h /tmp -p 55432 -U postgres -d spx_stats; fi
PSQL=(psql -v ON_ERROR_STOP=1 -q -At "$@")
builds=()
for f in "$D"/db/build/[0-9]*.sql; do
  case "${f##*/}" in
    165_champions_from_games.sql)
      builds+=("$D/db/build/340_fphl_clubs.sql" "$D/db/build/341_fphl_home_arenas.sql"
               "$D/db/build/342_fphl_standings_playoffs.sql" "$f");;
    250_memorial_cup.sql) ;; # The Cup reuses franchises built in 251.
    253_whl_standings_playoffs.sql) builds+=("$f" "$D/db/build/250_memorial_cup.sql");;
    340_fphl_clubs.sql|341_fphl_home_arenas.sql|342_fphl_standings_playoffs.sql) ;; # Run before the shared after-load steps.
    *) builds+=("$f");;
  esac
done
for f in "${builds[@]}"; do
  printf '%s ' "$(basename "$f")"
  start=$(date +%s)
  out=$("${PSQL[@]}" -f "$f" 2>&1) || { echo; echo "$out" | grep -E 'ERROR|DETAIL|CONTEXT'; exit 1; }
  echo "$out" | grep -E '\|' | tr '\n' ' ' || true
  echo "($(( $(date +%s) - start ))s)"
done
