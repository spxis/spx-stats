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
    183_season_notes.sql|196_title_not_awarded.sql|250_memorial_cup.sql) ;; # 183 and 196 refer to leagues built below; the Cup reuses the junior leagues' franchises.
    360_bchl_clubs.sql) builds+=("$f" "$D/db/build/250_memorial_cup.sql");;
    363_bchl_national_cup.sql) ;; # National finalists reuse the AJHL franchises built in 380.
    380_ajhl_clubs.sql) builds+=("$f" "$D/db/build/363_bchl_national_cup.sql");;
    400_sjhl_clubs.sql) builds+=("$f" "$D/db/build/250_memorial_cup.sql");; # The 1969 and 1970 SJHL entrants reuse the SJHL franchises.
    422_mjhl_standings_playoffs.sql|482_mhl_standings_playoffs.sql) builds+=("$f" "$D/db/build/178_alignment.sql");;
    *) builds+=("$f");;
  esac
done
builds+=("$D/db/build/183_season_notes.sql" "$D/db/build/196_title_not_awarded.sql")
for f in "${builds[@]}"; do
  printf '%s ' "$(basename "$f")"
  start=$(date +%s)
  out=$("${PSQL[@]}" -f "$f" 2>&1) || { echo; echo "$out" | grep -E 'ERROR|DETAIL|CONTEXT'; exit 1; }
  echo "$out" | grep -E '\|' | tr '\n' ' ' || true
  echo "($(( $(date +%s) - start ))s)"
done
