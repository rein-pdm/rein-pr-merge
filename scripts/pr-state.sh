#!/usr/bin/env bash
# Print one JSON line {"state": "open"|"merged"|"closed"|"unreadable", "error": ...}
# for a pull request. unreadable: gh could not give the state, and error holds
# its message. Exits 0 for every state once the link is valid.
set -uo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: pr-state.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

if ! raw="$(gh pr view "$number" --repo "$repo" --json state --jq .state 2>"$err")"; then
  jq -cn --arg e "$(cat "$err")" \
    '{state: "unreadable", error: ($e | if . == "" then "gh failed" else . end)}'
  exit 0
fi
case "$raw" in
  OPEN) state=open ;;
  MERGED) state=merged ;;
  CLOSED) state=closed ;;
  *)
    jq -cn --arg e "unknown state $raw" '{state: "unreadable", error: $e}'
    exit 0
    ;;
esac
jq -cn --arg s "$state" '{state: $s, error: "-"}'
