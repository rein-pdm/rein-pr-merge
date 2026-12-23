#!/usr/bin/env bash
# Print whether the PR gets CI. The answer comes from pr-handling's has-ci.sh,
# so pr-merge and pr-handling never disagree. Usage: has-ci.sh <pr-url | owner/repo#N>
# Exits nonzero with no answer when pr-handling is not installed.
set -euo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: has-ci.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi

pr_handling="$(readlink -f "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}" 2>/dev/null || printf %s "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}")"
if [[ ! -f "$pr_handling/scripts/has-ci.sh" ]]; then
  echo "has-ci.sh: pr-handling is not installed at $pr_handling" >&2
  exit 1
fi
exec bash "$pr_handling/scripts/has-ci.sh" "$ref"
