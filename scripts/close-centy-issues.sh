#!/usr/bin/env bash
# Close the Centy issues that a merged PR closes. GitHub closes a GitHub issue
# named after Closes, Fixes or Resolves; a Centy issue it does not, so this
# does. A Centy issue is https://github.com/<org>/.centy/issues/<N> or
# <org>/.centy#N, and only one of the PR's own org counts. Each open one gets
# a 🤖 comment that names the PR, then is closed, through issue-creation's
# issue.sh. One already closed is left as it is, so a rerun does nothing.
# Usage: close-centy-issues.sh <pr-url | owner/repo#N>
# Prints one result line: `none`, `closed <ref> ...`, `skipped: not merged`,
# or `failed: <reason>` (exit 1). A bad ref exits 2.
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: close-centy-issues.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
org="${url#https://github.com/}"
org="${org%%/*}"
ic=${REIN_ISSUE_CREATION:-$(readlink -f "$HOME/.config/rein/programs/npm/node_modules/issue-creation")}

if ! pr="$(gh pr view "$url" --json state,body)"; then
  echo "failed: cannot read $url"
  exit 1
fi
if [[ "$(jq -r .state <<<"$pr")" != MERGED ]]; then
  echo "skipped: not merged"
  exit 0
fi
esc="${org//./\\.}"
kw='(close[sd]?|fix(e[sd])?|resolve[sd]?):?[[:space:]]+'
ref="(https://github\.com/${esc}/\.centy/issues/|${esc}/\.centy#)([0-9]+)"
nums="$(jq -r '.body // ""' <<<"$pr" | grep -oiE "(^|[^[:alpha:]])${kw}${ref}" \
  | grep -oE '[0-9]+$' | sort -un)"
if [[ -z "$nums" ]]; then
  echo none
  exit 0
fi
closed=()
for n in $nums; do
  issue="https://github.com/$org/.centy/issues/$n"
  if ! state="$(sh "$ic/scripts/issue.sh" view "$issue" | jq -r .state)"; then
    echo "failed: cannot read $issue"
    exit 1
  fi
  [[ "$state" == CLOSED ]] && continue
  if ! printf '🤖 Fixed by %s, merged.\n' "$url" \
    | sh "$ic/scripts/issue.sh" comment "$issue" >/dev/null \
    || ! sh "$ic/scripts/issue.sh" close "$issue" >/dev/null; then
    echo "failed: cannot close $issue"
    exit 1
  fi
  closed+=("$issue")
done
if [[ ${#closed[@]} -eq 0 ]]; then
  echo none
else
  echo "closed ${closed[*]}"
fi
