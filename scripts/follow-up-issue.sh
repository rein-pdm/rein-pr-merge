#!/usr/bin/env bash
# Print `existing <url>` for the first open issue of the PR's repository that
# has the title "Review follow-ups for #N", else the first whose body has a
# line "Found in review of <pr-url>". Else print `none`. A line matches after
# its trailing spaces and carriage returns are cut, so #1 never matches #12.
# A bad ref exits 2. An API error exits 1.
# Usage: follow-up-issue.sh <pr-url | owner/repo#N>
# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: follow-up-issue.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%%/pull/*}"
num="${url##*/}"
# shortcut: reads the newest 1000 open issues; page through them if a repo has more.
issues="$(gh issue list -R "$repo" --state open --limit 1000 --json url,title,body)" || exit 1
found="$(printf '%s' "$issues" | jq -r --arg t "Review follow-ups for #$num" \
  '[.[] | select(.title == $t)][0].url // ""')" || exit 1
if [ -z "$found" ]; then
  found="$(printf '%s' "$issues" | jq -r --arg s "Found in review of $url" '
    [.[] | select((.body // "") | split("\n") | map(sub("[ \r]+$"; "")) | any(. == $s))]
    | .[0].url // ""')" || exit 1
fi
if [ -n "$found" ]; then
  echo "existing $found"
else
  echo none
fi
exit 0
