#!/usr/bin/env bash
# Print one JSON line {"state": "recorded"|"missing"|"unreadable", "error": ...}.
# Only comments by the account this agent acts as count. recorded: such a
# comment starts with 🤖 Merge record and has the line "- PR: <pr-url>".
# missing: the comments were read and none is that record. unreadable: a read
# failed, and error holds its message. Exits 0 for every state once the link
# is valid.
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: has-merge-record.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
owner=${BASH_REMATCH[1]}
repo=${BASH_REMATCH[2]}
number=${BASH_REMATCH[3]}
pr="https://github.com/$owner/$repo/pull/$number"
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
found="$(jq -s --arg pr "$pr" --arg me "$login" '
  any(.[]; .user.login == $me and (.body | startswith("🤖 Merge record"))
    and ((.body | split("\n")) | any(. == "- PR: " + $pr)))
' <<<"$lines" 2>"$err")" || fail "comment parse failed"
if [[ "$found" == true ]]; then
  jq -cn '{state: "recorded", error: "-"}'
else
  jq -cn '{state: "missing", error: "-"}'
fi
