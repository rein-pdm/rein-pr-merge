#!/usr/bin/env bash
# Fire and forget: after a merge, update every open PR whose base is the
# branch the merged PR went into, when that PR has no conflicts.
# Usage: update-base-children.sh <pr-url | owner/repo#N>
# Prints one line, "started: log <path>", and returns at once. The work runs
# detached and writes one line per PR to the log:
#   updated: #N | skipped: #N conflicts | failed: #N <reason>
# A failed update never fails the caller: GitHub refuses a PR with conflicts.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: update-base-children.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi

if [[ "${UPDATE_BASE_CHILDREN_WORKER:-}" != 1 ]]; then
  log="$(mktemp "${TMPDIR:-/tmp}/update-base-children.XXXXXX")"
  UPDATE_BASE_CHILDREN_WORKER=1 nohup setsid bash "$0" "$url" \
    >"$log" 2>&1 </dev/null &
  echo "started: log $log"
  exit 0
fi

[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

if [[ "$(gh api "repos/$repo/pulls/$number" --jq .merged)" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi
base="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"

children="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
  --jq ".[] | select(.base.ref == \"$base\") | .number")"
for child in $children; do
  # mergeable is null while GitHub computes it; update-branch refuses conflicts.
  if [[ "$(gh api "repos/$repo/pulls/$child" --jq .mergeable)" == false ]]; then
    echo "skipped: #$child conflicts"
    continue
  fi
  if err="$(gh api -X PUT "repos/$repo/pulls/$child/update-branch" 2>&1 >/dev/null)"; then
    echo "updated: #$child"
  else
    echo "failed: #$child $(tr '\n' ' ' <<<"$err")"
  fi
done
echo "done: base $base"
