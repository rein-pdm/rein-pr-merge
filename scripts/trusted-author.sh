#!/usr/bin/env bash
# Print true only when the PR author is trusted in a personal repo: the repo is
# owned by the gh account, and the author had a PR merged in a repo that
# account owns, or is "trusted": true in <login>/people people.json. Any API
# error prints false and exits 0. A ref that is not a pull request prints
# nothing and exits 2. Fail closed: no other output is ever a yes.
# Usage: trusted-author.sh <pr-url | owner/repo#N>
set -euo pipefail
# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: trusted-author.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
owner="${BASH_REMATCH[1]}"
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

# trusted: exit 0 only when every step succeeds and one trust rule holds.
# Each step ends in "|| return 1", so a failed call never reads as trusted.
trusted() {
  local login author merged people
  login=$(gh api user --jq .login 2>/dev/null) || return 1
  [[ -n "$login" ]] || return 1
  [[ "$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')" == \
     "$(printf '%s' "$login" | tr '[:upper:]' '[:lower:]')" ]] || return 1
  author=$(gh pr view "$number" --repo "$repo" --json author --jq .author.login 2>/dev/null) || return 1
  [[ -n "$author" ]] || return 1
  merged=$(gh search prs --author "$author" --owner "$login" --merged \
    --limit 1 --json number --jq length 2>/dev/null) || return 1
  if [[ "$merged" =~ ^[0-9]+$ ]] && (( merged > 0 )); then
    return 0
  fi
  people=$(gh api "repos/$login/people/contents/people.json" --jq .content \
    2>/dev/null | base64 -d | jq -r --arg a "$author" \
    '[.people[] | select((.github | ascii_downcase) == ($a | ascii_downcase)
      and .trusted == true)] | length') || return 1
  [[ "$people" =~ ^[0-9]+$ ]] && (( people > 0 ))
}

if trusted; then
  echo true
else
  echo false
fi
exit 0
