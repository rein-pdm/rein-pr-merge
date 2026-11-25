#!/usr/bin/env bash
# Print one JSON line {"state": "recorded"|"missing"|"unreadable", "error": ...}.
# recorded: a comment starts with 🤖 Merge record and has the line "- PR: <url>".
# missing: the comments were read and none is that record.
# unreadable: the comments could not be read. error holds the gh message.
# Exits 0 for every state, so the caller branches on state.
set -uo pipefail

url_re='^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$'
if [[ ! "${1:-}" =~ $url_re ]]; then
  echo "usage: has-merge-record.sh <pr-url>" >&2
  exit 2
fi
owner=${BASH_REMATCH[1]}
repo=${BASH_REMATCH[2]}
number=${BASH_REMATCH[3]}
pr="https://github.com/$owner/$repo/pull/$number"
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

# Comments as one JSON object per line, all pages, then one JSON array.
if ! lines="$(gh api --paginate "repos/$owner/$repo/issues/$number/comments" \
  --jq '.[] | tojson' 2>"$err")"; then
  jq -cn --arg e "$(cat "$err")" \
    '{state: "unreadable", error: ($e | if . == "" then "gh failed" else . end)}'
  exit 0
fi
if ! found="$(jq -s --arg pr "$pr" '
  any(.[]; (.body | startswith("🤖 Merge record"))
    and ((.body | split("\n")) | any(. == "- PR: " + $pr)))
' <<<"$lines" 2>"$err")"; then
  jq -cn --arg e "$(cat "$err")" \
    '{state: "unreadable", error: ($e | if . == "" then "jq failed" else . end)}'
  exit 0
fi
if [[ "$found" == true ]]; then
  jq -cn '{state: "recorded", error: "-"}'
else
  jq -cn '{state: "missing", error: "-"}'
fi
