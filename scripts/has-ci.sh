#!/usr/bin/env bash
# Print true when the repo of a PR runs CI on its recent PRs, else false.
# A check run or commit status with a real conclusion counts.
# Any API error exits nonzero with no stdout.
set -euo pipefail

if [[ ! "${1:-}" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/[0-9]+/?$ ]]; then
  echo "usage: has-ci.sh <pr-url>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"

shas="$(gh api "repos/$repo/pulls?state=all&per_page=10" --jq '.[].head.sha')"
for sha in $shas; do
  runs="$(gh api "repos/$repo/commits/$sha/check-runs" \
    --jq '.check_runs[].conclusion')"
  done_re='^(success|failure|neutral|cancelled|timed_out|action_required)$'
  if grep -Eq "$done_re" <<<"$runs"; then
    echo true
    exit 0
  fi
  statuses="$(gh api "repos/$repo/commits/$sha/statuses" --jq '.[].state')"
  if grep -Eq '^(success|failure|error)$' <<<"$statuses"; then
    echo true
    exit 0
  fi
done
echo false
