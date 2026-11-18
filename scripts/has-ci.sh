#!/usr/bin/env bash
# Print false when the PR's base branch has no .github/workflows (404).
# Otherwise print true when one of the last 10 PR heads has a check run or
# commit status with a real conclusion, else false.
# Any other API error exits nonzero with no stdout.
set -euo pipefail

if [[ ! "${1:-}" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$ ]]; then
  echo "usage: has-ci.sh <pr-url>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

base="$(gh api "repos/$repo/pulls/$number" --jq '.base.ref')"
if ! err="$(gh api -X GET "repos/$repo/contents/.github/workflows" -f ref="$base" 2>&1 >/dev/null)"; then
  if grep -q 'Not Found (HTTP 404)' <<<"$err"; then
    echo false
    exit 0
  fi
  echo "$err" >&2
  exit 1
fi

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
