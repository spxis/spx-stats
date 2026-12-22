#!/bin/bash
# Tests that a game at fault is held back and the rest of its league still loads (scripts/daily/apply.py), end to end: the real apply(), migrations,
# build step and checks on a scratch Postgres (Docker, removed by name afterwards), made-up clubs and games. No DS1, no network. Needs psql.
#   bash scripts/daily/test/held-test.sh [port]      (port in 7740-7749, default 7743)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="${1:-7743}"
NAME="spx-held-test-$PORT"
docker rm -f "$NAME" >/dev/null 2>&1
docker run -d --name "$NAME" -e POSTGRES_HOST_AUTH_METHOD=trust -p 127.0.0.1:$PORT:5432 postgres:17-alpine >/dev/null || { echo "docker failed"; exit 1; }
trap 'docker rm -f "$NAME" >/dev/null 2>&1' EXIT
for i in $(seq 1 40); do docker exec "$NAME" pg_isready -U postgres >/dev/null 2>&1 && break; sleep 1; done
sleep 2
python3 -I "$HERE/held_test.py" "$PORT"
