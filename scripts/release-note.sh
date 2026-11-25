#!/usr/bin/env bash
# Print one JSON line {"state": "recorded"|"missing"|"unreadable", "error": ...}.
# recorded: a comment by the account this agent acts as starts with
# 🤖 Released by, and is newer than the last 🤖 Claimed by comment.
# missing: none is. unreadable: a read failed, and error holds its message.
# Exits 0 for every state once the link is valid.
set -uo pipefail

url_re='^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$'
if [[ ! "${1:-}" =~ $url_re ]]; then
  echo "usage: release-note.sh <pr-url>" >&2
  exit 2
fi
owner=${BASH_REMATCH[1]}
repo=${BASH_REMATCH[2]}
number=${BASH_REMATCH[3]}
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

fail() {
  jq -cn --arg e "$(cat "$err")" --arg d "$1" \
    '{state: "unreadable", error: ($e | if . == "" then $d else . end)}'
  exit 0
}
login="$(gh api user --jq .login 2>"$err")" || fail "gh api user failed"
lines="$(gh api --paginate "repos/$owner/$repo/issues/$number/comments" \
  --jq '.[] | tojson' 2>"$err")" || fail "comment read failed"
found="$(jq -s --arg me "$login" '
  (map(select(.body | startswith("🤖 Claimed by")) | .created_at) | max // "")
    as $claimed
  | any(.[]; .user.login == $me and (.body | startswith("🤖 Released by"))
    and .created_at > $claimed)
' <<<"$lines" 2>"$err")" || fail "comment parse failed"
if [[ "$found" == true ]]; then
  jq -cn '{state: "recorded", error: "-"}'
else
  jq -cn '{state: "missing", error: "-"}'
fi
