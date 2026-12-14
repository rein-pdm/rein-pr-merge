#!/usr/bin/env bash
# After a merge, start program-improvement on the merged pull request, detached,
# so the merge never waits for it. It runs only for a repo with the GitHub topic
# rein-program, and only when program-improvement is installed.
# Usage: improve-program.sh <pr-url | owner/repo#N>
# Prints one line: "started: log <path>", "skipped: not a rein program",
# "skipped: program-improvement not installed" or "skipped: topics unreadable".
# Every skip exits 0, so a failure here never fails the merge.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: improve-program.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"

if ! topic="$(gh api "repos/$repo/topics" --jq '.names | contains(["rein-program"])' 2>/dev/null)"; then
  echo "skipped: topics unreadable"
  exit 0
fi
if [[ "$topic" != true ]]; then
  echo "skipped: not a rein program"
  exit 0
fi
modules="${REIN_NODE_MODULES:-$HOME/.config/rein/programs/npm/node_modules}"
if [[ ! -d "$modules/program-improvement" ]]; then
  echo "skipped: program-improvement not installed"
  exit 0
fi

log="$(mktemp "${TMPDIR:-/tmp}/program-improvement.XXXXXX")"
# setsid is not on macOS: there nohup alone keeps the run past the caller.
sid=setsid
command -v setsid >/dev/null || sid=
nohup $sid rein start program-improvement --input "pr=$url" >"$log" 2>&1 </dev/null &
echo "started: log $log"
