#!/bin/bash
# Tests for scripts/mac/deploy-prebuilt.sh, and for scripts/deploy.sh reading its result. No network, no Docker, no Vercel, no DS1: the scripts run from
# a scratch repo; docker, vercel, curl, pnpm, node, lsof and security are stubs that log their calls, and same-data.py, the logo export and the
# sign-in check are stand-ins. Run from the repo root:
#   bash scripts/mac/test/deploy-prebuilt-test.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$HERE/../.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# ---- the scratch repo: the real scripts, with the parts that reach a database replaced ----
R="$TMP/repo"; mkdir -p "$R/web" "$R/scripts"
cp -R "$SCRIPTS/mac" "$SCRIPTS/runlog" "$SCRIPTS/logos" "$SCRIPTS/handoff" "$R/scripts/"
cp "$SCRIPTS/deploy.sh" "$R/scripts/"
printf 'import os, sys\nopen(os.environ["LOG"], "a").write("same-data\\n")\nsys.exit(int(os.environ.get("STUB_SAME", "0")))\n' > "$R/scripts/mac/same-data.py"
printf 'import os\nopen(os.environ["LOG"], "a").write("logo-export\\n")\n' > "$R/scripts/logos/export_hosted.py"
echo '{"version":"0.0.0"}' > "$R/web/package.json"
g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid "$@"; }
git init -q --bare "$TMP/origin.git"; git init -q "$R"; g add -A; g commit -qm init; g remote add origin "$TMP/origin.git"
g push -q origin HEAD:main 2>/dev/null; g fetch -q origin
SHA="$(g rev-parse HEAD)"

B="$TMP/bin"; mkdir -p "$B"; export LOG="$TMP/calls.log"
stub() { cat > "$B/$1"; chmod +x "$B/$1"; }
stub vercel <<'EOF'
#!/bin/sh
echo "vercel $*" >> "$LOG"
case "$1" in
  pull) mkdir -p .vercel; printf 'AUTH_GOOGLE_ID=""\nAUTH_GOOGLE_SECRET=""\nAUTH_SECRET=""\n' > .vercel/.env.production.local ;;
  build)
    echo "build SPX_REST_URL=${SPX_REST_URL:-unset}" >> "$LOG"
    [ "${STUB_BUILD:-}" != fail ] || exit 1
    mkdir -p .vercel/output/functions/en
    if [ "${STUB_BUILD:-}" = signedout ]; then echo '<header></header>'; else echo '<a class="signin-link">Sign in</a>'; fi > .vercel/output/functions/en/s.prerender-fallback.html ;;
  deploy)
    case "${STUB_DEPLOY:-}" in
      json) printf '{\n  "deployment": {\n    "id": "dpl_JsonStub2",\n    "url": "spx-stats-json.vercel.app",\n    "inspectorUrl": "https://vercel.com/team/spx-stats/dpl_JsonStub2"\n  },\n  "previous": "spx-stats-old.vercel.app"\n}\n' ;;
      noisy) printf 'Queued\nBuilding\nProduction: https://spx-stats-noisy.vercel.app [41s]\nhttps://spx-stats-noisy.vercel.app\n' ;;
      nourl) echo '}' ;;
      fail) exit 1 ;;
      *) echo "https://spx-stats-new.vercel.app" ;;
    esac ;;
  inspect) echo "id dpl_StubDeploy1" ;;
  list) if [ -f "$LOG.removed" ]; then old=; else old=',{"url":"spx-stats-older.vercel.app","state":"READY"}'; fi
    echo "{\"deployments\":[{\"url\":\"spx-stats-new.vercel.app\",\"state\":\"READY\"},{\"url\":\"spx-stats-old.vercel.app\",\"state\":\"READY\"}$old]}" ;;
  remove) : > "$LOG.removed" ;;
esac
EOF
stub docker <<'EOF'
#!/bin/sh
echo "docker $1" >> "$LOG"
[ "$1" != inspect ] || echo true
EOF
stub curl <<'EOF'
#!/bin/sh
printf 200
EOF
stub liveauth <<'EOF'
#!/bin/sh
echo "liveauth $*" >> "$LOG"
case "${STUB_AUTH:-ok}" in
  unverified) echo "live-auth: UNVERIFIED: sign-in was NOT checked (HTTP 429)"; exit 3 ;;
  broken) echo "live-auth: FAILED: sign-in is not working"; echo "roll back now with:  vercel promote https://spx-stats-old.vercel.app"; exit 1 ;;
  *) echo "live-auth: ok" ;;
esac
EOF
stub logopython <<'EOF'
#!/bin/sh
[ "$1" = -c ] && exit 0
echo "logo-render $*" >> "$LOG"
while [ $# -gt 0 ]; do [ "$1" = --web ] && { mkdir -p "$2/public/team-logos"; echo '{}' > "$2/public/team-logos/manifest.json"; }; shift; done
EOF
printf '#!/bin/sh\nexit 0\n' | stub pnpm
printf '#!/bin/sh\nexit 0\n' | stub node
printf '#!/bin/sh\nexit 1\n' | stub lsof
printf '#!/bin/sh\nexit 1\n' | stub security

export PATH="$B:$PATH" HOME="$TMP/home" TMPDIR="$TMP/tmp" RUNLOG=0; mkdir -p "$HOME" "$TMPDIR"
export SPX_HOSTS_CONFIG="$TMP/no-hosts" SPX_DS1_HOST=192.0.2.10 SPX_DS1_PORT=55440 SPX_DS1_DB_PASSWORD=stub-pw SPX_PSQL=true
export TURSO_DATABASE_URL=libsql://stub.invalid TURSO_READ_TOKEN=stub SPX_CHECK_LIVE_AUTH="$B/liveauth" SPX_LOGO_PYTHON="$B/logopython"
unset SPX_LOGO_COPIES SPX_REST_URL
for t in vercel docker curl pnpm node lsof security; do [ "$(command -v "$t")" = "$B/$t" ] || { echo "the $t stub is not first on PATH; not running"; exit 1; }; done

RES="$TMP/result.json"
# run [VAR=value ...] -- [deploy-prebuilt.sh arguments]: sets out and rc; the calls are in $LOG and the result in $RES
run() {
  local e=()
  while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
  : > "$LOG"; rm -f "$LOG.removed" "$RES"
  out="$(env "${e[@]+"${e[@]}"}" bash "$R/scripts/mac/deploy-prebuilt.sh" --result "$RES" "$@" 2>&1)"; rc=$?
}
res() { jq -r ".$1" "$RES"; }
line() { grep -nE "$1" "$LOG" | head -1 | cut -d: -f1; }
logged() { grep -qE "$1" "$LOG"; }

echo "success"
run --
expect "exit 0" "[ $rc = 0 ]"
expect "order: same data, pull, logo files, build, deploy, sign-in, prune" "[ \$(line '^same-data') -lt \$(line '^vercel pull') ] && [ \$(line '^vercel pull') -lt \$(line '^logo-export') ] && [ \$(line '^logo-export') -lt \$(line '^vercel build') ] && [ \$(line '^vercel build') -lt \$(line '^vercel deploy') ] && [ \$(line '^vercel deploy') -lt \$(line '^liveauth') ] && [ \$(line '^liveauth') -lt \$(line '^vercel remove') ]"
expect "the build reads the local PostgREST" "logged '^build SPX_REST_URL=http://127.0.0.1:7790/$'"
expect "it uploads the prebuilt output" "logged '^vercel deploy --prebuilt --prod'"
expect "the result file names the url, the dpl id and a good sign-in" "[ \$(res url) = https://spx-stats-new.vercel.app ] && [ \$(res dpl) = dpl_StubDeploy1 ] && [ \$(res sign_in) = ok ] && [ \$(res exit) = 0 ]"
expect "only the third deployment is removed" "[ \$(grep -c '^vercel remove' $LOG) = 1 ] && logged '^vercel remove spx-stats-older\.'"
expect "each removal names its deployment: without that the CLI refuses" "logged '^vercel remove (spx-stats-older\.[^ ]+) --safe --confirm-name \1 '"
expect "logo copies are off by default: no render" "! logged '^logo-render' && res logo_copies | grep -q '^logo copies: off'"
run SPX_LOGO_COPIES=1 --
expect "SPX_LOGO_COPIES=1 renders them from the local PostgREST, before the build" "logged '^logo-render .*--rest http://127.0.0.1:7790/' && [ \$(line '^logo-render') -lt \$(line '^vercel build') ] && [ \"\$(res logo_copies)\" = 'logo copies: rendered' ]"

echo "DS1 differs from production"
run STUB_SAME=1 --
expect "exit 1 with the reason" "[ $rc = 1 ] && res reason | grep -q 'DS1 is not what production serves' && [ \"\$(res stage)\" = 'same-data check' ]"
expect "nothing built, deployed or pruned" "! logged '^vercel (pull|build|deploy|remove)' && [ -z \"\$(res url)\" ]"
run STUB_SAME=2 --
expect "a side that cannot be read stops too" "[ $rc = 1 ] && res reason | grep -q 'could not compare' && ! logged '^vercel deploy'"

echo "the build fails"
run STUB_BUILD=fail --
expect "exit 1 with the reason" "[ $rc = 1 ] && [ \"\$(res reason)\" = 'the build failed' ] && [ \$(res stage) = build ]"
expect "nothing deployed or pruned, PostgREST removed, no temp copy left" "! logged '^vercel (deploy|remove)' && logged '^docker rm' && [ -z \"\$(ls $TMPDIR | grep spx-prebuilt)\" ]"
run STUB_BUILD=signedout --
expect "a build with no sign-in control is not deployed" "[ $rc = 1 ] && res reason | grep -q 'no sign-in control' && ! logged '^vercel deploy'"

echo "sign-in UNVERIFIED (check-live-auth.sh exit 3)"
run STUB_AUTH=unverified --
expect "exit 3, unverified, never ok" "[ $rc = 3 ] && [ \$(res sign_in) = unverified ] && res sign_in_note | grep -q 'HTTP 429' && printf '%s' \"\$out\" | grep -q 'SIGN-IN UNVERIFIED' && ! printf '%s' \"\$out\" | grep -q 'sign-in is broken'"
expect "checked once; the prune keeps the previous deployment" "[ \$(grep -c '^liveauth' $LOG) = 1 ] && logged '^vercel remove' && ! logged '^vercel remove .*spx-stats-old\\.'"

echo "sign-in broken"
run STUB_AUTH=broken --
expect "exit 1, failed, with the rollback command" "[ $rc = 1 ] && [ \$(res sign_in) = failed ] && res sign_in_note | grep -q 'vercel promote'"
expect "the result still names the deployment" "[ \$(res url) = https://spx-stats-new.vercel.app ]"
expect "nothing is pruned" "! logged '^vercel (list|remove)'"

echo "what vercel deploy prints"
run STUB_DEPLOY=json --
expect "a JSON block: url and dpl id come from it" "[ $rc = 0 ] && [ \$(res url) = https://spx-stats-json.vercel.app ] && [ \$(res dpl) = dpl_JsonStub2 ] && logged '^liveauth --new https://spx-stats-json.vercel.app$' && ! logged '^vercel inspect'"
run STUB_DEPLOY=noisy --
expect "progress lines: the url is found, the dpl id is asked for" "[ \$(res url) = https://spx-stats-noisy.vercel.app ] && [ \$(res dpl) = dpl_StubDeploy1 ] && logged '^vercel inspect'"
run STUB_DEPLOY=nourl --
expect "no URL at all: a failure that says to check, nothing pruned" "[ $rc = 1 ] && res reason | grep -q 'printed no URL' && [ -z \"\$(res url)\" ] && ! logged '^vercel remove'"
run STUB_DEPLOY=fail --
expect "a failed upload: the reason, no sign-in check, nothing pruned" "[ $rc = 1 ] && [ \"\$(res reason)\" = 'the deploy failed' ] && ! logged '^liveauth|^vercel remove'"

echo "--remote-build"
run -- --remote-build
expect "no Docker, no comparison, no local build" "[ $rc = 0 ] && ! logged '^(docker|same-data|vercel pull|vercel build)'"
expect "logo files, then Vercel's own build, sign-in check and prune" "[ \$(line '^logo-export') -lt \$(line '^vercel deploy --prod') ] && logged '^liveauth' && logged '^vercel remove' && printf '%s' \"\$out\" | grep -q 'reads PRODUCTION'"
run -- --remote-build --check-only
expect "--remote-build with --check-only is refused" "[ $rc = 1 ] && ! logged '^vercel'"

echo "deploy.sh with the real deploy-prebuilt.sh"
# deploy.sh puts the real tool folders first on PATH, so the wrapper puts the stubs back in front.
stub wrap <<EOF
#!/bin/bash
export PATH="$B:\$PATH"
[ "\$(command -v vercel)" = "$B/vercel" ] && [ "\$(command -v docker)" = "$B/docker" ] || exit 99
exec bash "$R/scripts/mac/deploy-prebuilt.sh" "\$@"
EOF
printf '#!/bin/sh\necho "task $*" >> "$LOG"\n' | stub task
export SPX_HANDOFF_DIR="$TMP/handoff" SPX_REPO="$R" SPX_NO_FETCH=1 SPX_TASK_CMD="$B/task" SPX_DEPLOY_CMD="$B/wrap" SPX_VERCEL_BYPASS=stub SPX_ACTOR=test-actor
T=cmvtest0000000000000001
hand() {
  : > "$LOG"; rm -f "$LOG.removed"; rm -rf "$SPX_HANDOFF_DIR"; mkdir -p "$SPX_HANDOFF_DIR"
  jq --arg id "$T" --arg sha "${SHA:0:7}" '.ticket_id=$id | .commits=[$sha] | .site_only=true | .pages=[] | del(.migrations,.turso_tables)' "$R/scripts/handoff/examples/site-ready.json" > "$SPX_HANDOFF_DIR/$T.json"
}
last() { jq -r ".history[-1].$1" "$SPX_HANDOFF_DIR/replies/$T.json"; }
hand; out="$(bash "$R/scripts/deploy.sh" 2>&1)"; rc=$?
expect "success: deployed, ticket done" "[ $rc = 0 ] && [ \$(last status) = deployed ] && [ \$(last deployment) = dpl_StubDeploy1 ] && logged '^task done $T'"
hand; out="$(STUB_SAME=1 bash "$R/scripts/deploy.sh" 2>&1)"; rc=$?
expect "data differs: the reason reaches the reply and the summary, no ticket done" "[ $rc = 1 ] && last detail | grep -q 'DS1 is not what production serves' && printf '%s' \"\$out\" | sed -n '/---- summary/,\$p' | grep -q 'DS1 is not what production serves' && ! logged '^task'"
hand; out="$(STUB_AUTH=unverified bash "$R/scripts/deploy.sh" 2>&1)"; rc=$?
expect "unverified: deployed, checks skipped, checked once" "[ $rc = 0 ] && last detail | grep -q 'checks skipped: sign-in NOT verified' && [ \$(grep -c '^liveauth' $LOG) = 1 ]"
hand; out="$(STUB_AUTH=broken bash "$R/scripts/deploy.sh" 2>&1)"; rc=$?
expect "broken: failed, nothing pruned, no ticket done" "[ $rc = 1 ] && [ \$(last status) = failed ] && ! logged '^task|^vercel remove'"

echo "static"
expect "bash -n" "bash -n $SCRIPTS/mac/deploy-prebuilt.sh && bash -n $SCRIPTS/mac/lib/vercel-output.sh"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
