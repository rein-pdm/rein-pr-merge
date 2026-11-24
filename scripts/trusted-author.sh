#!/usr/bin/env bash
# Print true only when the PR author is trusted in a personal repo: the repo is
# owned by the gh account, and the author had a PR merged in a repo that
# account owns, or is "trusted": true in <login>/people people.json. Any API
# error prints false and exits 0. A URL that is not a pull request prints
# false and exits 2. Fail closed: no other output is ever a yes.
# Usage: trusted-author.sh <https://github.com/owner/repo/pull/N>
set -euo pipefail
url="${1:-}"
if [[ ! "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]; then
  echo "usage: trusted-author.sh <https://github.com/owner/repo/pull/N>" >&2
  echo false
  exit 2
fi
owner="${BASH_REMATCH[1]}"

# trusted: exit 0 only when every step succeeds and one trust rule holds.
# Each step ends in "|| return 1", so a failed call never reads as trusted.
trusted() {
  local login author merged people
  login=$(gh api user --jq .login 2>/dev/null) || return 1
  [[ -n "$login" ]] || return 1
  [[ "$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')" == \
     "$(printf '%s' "$login" | tr '[:upper:]' '[:lower:]')" ]] || return 1
  author=$(gh pr view "$url" --json author --jq .author.login 2>/dev/null) || return 1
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
