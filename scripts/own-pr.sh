#!/usr/bin/env bash
# Print true only when the author of a PR is the GitHub account gh acts as.
# An API error or an empty login on either side prints false and exits 0.
# A PR that is not a URL or owner/repo#N prints nothing and exits 2.
# Fail closed: no output is ever a yes.
# Usage: own-pr.sh <pr-url | owner/repo#N>
# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: own-pr.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
number="${url##*/}"
author="$(gh pr view "$number" --repo "$repo" --json author --jq .author.login 2>/dev/null || true)"
me="$(gh api user --jq .login 2>/dev/null || true)"
if [[ -n "$author" && -n "$me" && "$author" == "$me" ]]; then
  echo true
else
  echo false
fi
exit 0
