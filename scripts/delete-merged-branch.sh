#!/usr/bin/env bash
# Delete the head branch of a merged PR, after its open child PRs point at the
# merged PR's base branch, so that the delete does not close them.
# Usage: delete-merged-branch.sh <pr-url | owner/repo#N>
# Prints one line per step, then one result line. The first word of the result
# is deleted, skipped or failed:
#   skipped: not merged | fork branch | default branch
#   deleted: already gone | <branch>
#   failed: <reason>            (exit 1; the caller never retries)
# Only a branch in the PR's own repo is deleted: a fork head is skipped.
set -euo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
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

# Each open PR based on the branch is pointed at the merged PR's base branch
# first. For a stacked PR that is its parent, not the default branch.
target="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"
# The rows are number and base branch, tab-separated.
open_rows="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
  --jq '.[] | [.number, .base.ref] | @tsv')"
while IFS=$'\t' read -r child base; do
  [[ "$base" == "$ref" ]] || continue
  if ! err="$(gh api -X PATCH "repos/$repo/pulls/$child" -f base="$target" \
    2>&1 >/dev/null)"; then
    echo "failed: retarget #$child: $(tr '\n' ' ' <<<"$err")"
    exit 1
  fi
  echo "retargeted: #$child to $target"
done <<<"$open_rows"

if ! err="$(gh api -X DELETE "repos/$repo/git/refs/heads/$ref" 2>&1 >/dev/null)"; then
  echo "failed: delete $ref: $(tr '\n' ' ' <<<"$err")"
  exit 1
fi
echo "deleted: $ref"
