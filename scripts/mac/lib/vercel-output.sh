# shellcheck shell=bash
# Reading what `vercel deploy` printed on stdout. Source it; never run it.
#
#   vercel_url <output>   the deployment URL, or nothing. Older CLIs print the URL as the last line; newer ones may print a JSON block,
#                         whose last line is "}" (a ticket on 2026-10-19 read "deployed }"). So: a JSON document first (its first
#                         *.vercel.app host; a vercel.com page is not one), else the last *.vercel.app URL in the text.
#   vercel_dpl <output>   the dpl_ id in the same output, when it names one.

vercel_url() {
  local out="$1" u=""
  if printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    u="$(printf '%s' "$out" | jq -r '[.. | strings | select(test("(^|//)[A-Za-z0-9-]+\\.vercel\\.app(/|$)"))] | first // empty' 2>/dev/null)"
  fi
  [ -n "$u" ] || u="$(printf '%s\n' "$out" | grep -oE '(https://)?[A-Za-z0-9-]+\.vercel\.app' | tail -1)"
  u="$(printf '%s' "$u" | grep -oE '[A-Za-z0-9-]+\.vercel\.app' | head -1)"
  [ -z "$u" ] || u="https://$u"
  printf '%s' "$u"
}
vercel_dpl() { printf '%s\n' "$1" | grep -oE 'dpl_[A-Za-z0-9]+' | head -1; }
