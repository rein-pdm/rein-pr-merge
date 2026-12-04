#!/usr/bin/env bash
# Print false when the PR's base branch has no .github/workflows (404).
# Otherwise look at the PR's own head commit. Print true when it has a check
# suite with check runs, or any commit status. Print false when it has neither
# and its commit is older than HAS_CI_GRACE_SECONDS (default 600): no CI runs
# on it, so the caller uses the local gate. A fresh head with neither falls
# through to the repo-wide check: print true when one of the last 10 PR heads
# has a check run or commit status with a real conclusion, else false.
# Any other API error exits nonzero with no stdout.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: has-ci.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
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

head_sha="$(gh api "repos/$repo/pulls/$number" --jq '.head.sha')"
suites="$(gh api "repos/$repo/commits/$head_sha/check-suites" \
  --jq '[.check_suites[] | select(.latest_check_runs_count > 0)] | length')"
head_statuses="$(gh api "repos/$repo/commits/$head_sha/statuses" --jq length)"
if [[ "$suites" -gt 0 || "$head_statuses" -gt 0 ]]; then
  echo true
  exit 0
fi
# No check ran on this head. An old head never gets one (path filters, push-only
# workflows). A fresh head may still be waiting for its workflow to register.
committed="$(gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date')"
committed_at="$(date -d "$committed" +%s)"
if (( $(date +%s) - committed_at > ${HAS_CI_GRACE_SECONDS:-600} )); then
  echo false
  exit 0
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
