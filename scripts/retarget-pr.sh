#!/usr/bin/env bash
# Point a PR at another base branch with the REST API. `gh pr edit --base`
# fails on the Projects (classic) GraphQL error, so this never uses it.
# Usage: retarget-pr.sh <pr-url | owner/repo#N> <base>
# Prints retargeted: <url> base=<base> on success. A refusal prints refused and
# exits 1. A usage error prints nothing on stdout and exits 2.
set -euo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
usage="usage: retarget-pr.sh <pr-url | owner/repo#N> <base>"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "$usage" >&2
  exit 2
fi
base="${2:-}"
if [[ ! "$base" =~ ^[A-Za-z0-9._/-]+$ || "$base" == -* || "$base" == *..* ]]; then
  echo "$usage" >&2
  exit 2
fi

repo="$(sed -E 's#^https://github\.com/([^/]+/[^/]+)/pull/.*#\1#' <<<"$url")"
number="${url##*/}"
if ! got="$(gh api -X PATCH "repos/$repo/pulls/$number" -f base="$base" --jq .base.ref)"; then
  echo "refused: the retarget of $url to $base failed"
  exit 1
fi
if [[ "$got" != "$base" ]]; then
  echo "refused: $url has base $got, not $base"
  exit 1
fi
echo "retargeted: $url base=$base"
