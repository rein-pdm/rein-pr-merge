#!/usr/bin/env bash
# Close the Centy issues that a merged PR closes. GitHub closes a GitHub issue
# named after Closes, Fixes or Resolves; a Centy issue it does not, so this
# does. A Centy issue is https://github.com/<org>/.centy/issues/<N> or
# <org>/.centy#N, and only one of the PR's own org counts. Each open one gets
# a 🤖 comment that names the PR, then is closed, through issue-creation's
# issue.sh. One already closed is left as it is, and a comment that names the PR
# is not posted twice, so a rerun is safe.
# Usage: close-centy-issues.sh <pr-url | owner/repo#N>
# Prints one result line: `none`, `closed <ref> ...`, `skipped: not merged`,
# or `failed: <call and cause> ... rerun: close-centy-issues.sh <pr-url>`
# (exit 1). A bad ref exits 2.
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: close-centy-issues.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
org="${url#https://github.com/}"
org="${org%%/*}"
tracker="$dir/issue-tracker.sh"
run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
closed=()
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

# fail <call>: one line with the call, the first stderr line and the next step.
fail() {
  local cause done_list=""
  cause="$(head -n 1 "$err")"
  [[ ${#closed[@]} -eq 0 ]] || done_list=" Closed before this: ${closed[*]}."
  echo "failed: cannot $1: ${cause:-no error output}.$done_list Run code: $run_code." \
    "Fix the cause, then rerun: close-centy-issues.sh $url"
  exit 1
}

pr="$(gh pr view "$url" --json state,body 2>"$err")" || fail "read $url (gh pr view)"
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
owner=""
for n in $nums; do
  issue="https://github.com/$org/.centy/issues/$n"
  view="$(bash "$tracker" view "$issue" 2>"$err")" || fail "view $issue"
  state="$(jq -r '.state // empty' <<<"$view" 2>"$err")"
  [[ "$state" == CLOSED ]] && continue
  [[ "$state" == OPEN ]] || fail "view $issue: no state in the answer"
  if ! jq -e --arg m "fixed by $url, merged." \
    'any(.comments[]?; .body | ascii_downcase | contains($m | ascii_downcase))' \
    <<<"$view" >/dev/null 2>&1; then
    # A Centy comment has no author field, so the text names the owner.
    if [[ -z "$owner" ]]; then
      owner="$(gh api user --jq .login 2>"$err")" && [[ -n "$owner" ]] \
        || fail "read the owner name (gh api user)"
    fi
    printf "🤖 %s's Agent: fixed by %s, merged.\n" "$owner" "$url" \
      | bash "$tracker" comment "$issue" >/dev/null 2>"$err" || fail "comment on $issue"
  fi
  bash "$tracker" close "$issue" >/dev/null 2>"$err" || fail "close $issue"
  closed+=("$issue")
done
if [[ ${#closed[@]} -eq 0 ]]; then
  echo none
else
  echo "closed ${closed[*]}"
fi
