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
    196_title_not_awarded.sql) ;; # Some leagues in the seed are built later.
    250_memorial_cup.sql) ;; # The Cup reuses franchises built in 251.
    253_whl_standings_playoffs.sql) builds+=("$f" "$D/db/build/250_memorial_cup.sql");;
    422_mjhl_standings_playoffs.sql) builds+=("$f" "$D/db/build/178_alignment.sql");;
    *) builds+=("$f");;
  esac
done
builds+=("$D/db/build/196_title_not_awarded.sql")
for f in "${builds[@]}"; do
  printf '%s ' "$(basename "$f")"
  start=$(date +%s)
  out=$("${PSQL[@]}" -f "$f" 2>&1) || { echo; echo "$out" | grep -E 'ERROR|DETAIL|CONTEXT'; exit 1; }
  echo "$out" | grep -E '\|' | tr '\n' ' ' || true
  echo "($(( $(date +%s) - start ))s)"
done
