#!/usr/bin/env bash
# Delete the head branch of a merged PR. An open PR based on that branch is a
# stacked child: the branch is kept, so the child is not closed, and the child
# is never retargeted silently. Each child gets one 🤖 note and a restack line.
# Usage: delete-merged-branch.sh <pr-url | owner/repo#N>
# Prints one line per step, then one result line. The first word of the result
# is deleted, skipped or failed:
#   skipped: not merged | fork branch | default branch
#   skipped: stacked child #<N> needs pr-split restack[, and <k> more]
#   deleted: already gone | <branch>
#   failed: <reason>            (exit 1; the caller never retries)
# Step lines before the result: restack: #<N> needs pr-split (one per child).
# Only a branch in the PR's own repo is deleted: a fork head is skipped.
set -euo pipefail

trap 'echo "failed: error at line $LINENO"; exit 1' ERR

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: delete-merged-branch.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

merged="$(gh api "repos/$repo/pulls/$number" --jq .merged)"
if [[ "$merged" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi

head_repo="$(gh api "repos/$repo/pulls/$number" --jq '.head.repo.full_name // ""')"
if [[ "$head_repo" != "$repo" ]]; then
  echo "skipped: fork branch"
  exit 0
fi

ref="$(gh api "repos/$repo/pulls/$number" --jq .head.ref)"
default="$(gh api "repos/$repo" --jq .default_branch)"
if [[ "$ref" == "$default" ]]; then
  echo "skipped: default branch"
  exit 0
fi

# A 404 means the branch is already gone; any other error is a failure.
if ! err="$(gh api "repos/$repo/git/ref/heads/$ref" 2>&1 >/dev/null)"; then
  if grep -q 'HTTP 404' <<<"$err"; then
    echo "deleted: already gone"
    exit 0
  fi
  echo "failed: read $ref: $(tr '\n' ' ' <<<"$err")"
  exit 1
fi

# Each open PR based on the branch is a stacked child. It is never retargeted:
# it gets one note that says it needs a pr-split restack, and the branch stays.
# The rows are number and base branch, tab-separated.
open_rows="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
  --jq '.[] | [.number, .base.ref] | @tsv')"
children=()
while IFS=$'\t' read -r child base; do
  [[ "$base" == "$ref" ]] || continue
  body="🤖 Parent PR #$number merged. Its branch $ref is not deleted.
This PR depends on $ref and needs a restack with pr-split before merge.
No base was changed."
  if ! err="$(gh pr comment "https://github.com/$repo/pull/$child" \
    --body "$body" 2>&1 >/dev/null)"; then
    echo "failed: note on #$child: $(head -n 1 <<<"$err")"
    exit 1
  fi
  echo "restack: #$child needs pr-split"
  children+=("$child")
done <<<"$open_rows"

if [[ "${#children[@]}" -gt 0 ]]; then
  first="${children[0]}"
  more=""
  if [[ "${#children[@]}" -gt 1 ]]; then
    more=", and $((${#children[@]} - 1)) more"
  fi
  echo "skipped: stacked child #$first needs pr-split restack$more"
  exit 0
fi

if ! err="$(gh api -X DELETE "repos/$repo/git/refs/heads/$ref" 2>&1 >/dev/null)"; then
  echo "failed: delete $ref: $(tr '\n' ' ' <<<"$err")"
  exit 1
fi
echo "deleted: $ref"
