#!/usr/bin/env bash
# Print {"recorded": true} when a merge record of the pull request is on it,
# else {"recorded": false}. The record is the comment this program posts: it
# starts with 🤖 Merge record and has a line "- PR: <pr-url>". A failed read
# prints true, so a second record is never posted.
# shortcut: a failed read counts as recorded, so a missing record is never posted twice.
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

# Comments as one JSON object per line, all pages, then one JSON array.
lines="$(gh api --paginate "repos/$owner/$repo/issues/$number/comments" \
  --jq '.[] | tojson')" || { echo '{"recorded": true}'; exit 0; }
found="$(jq -s --arg pr "$pr" '
  any(.[]; (.body | startswith("🤖 Merge record"))
    and ((.body | split("\n")) | any(. == "- PR: " + $pr)))
' <<<"$lines")" || { echo '{"recorded": true}'; exit 0; }
echo "{\"recorded\": $found}"
