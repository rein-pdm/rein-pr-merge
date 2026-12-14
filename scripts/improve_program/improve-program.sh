#!/usr/bin/env bash
# After a merge, start program-improvement on the merged pull request, detached,
# so the merge never waits for it. A headless Haiku session steps the program to
# its end. It runs only for a repo with rein.json at its root, and only when
# program-improvement is installed.
# Usage: improve-program.sh <pr-url | owner/repo#N>
# Prints one line: "started: pid <n>, log <path>" or "skipped: <reason>".
# Every skip exits 0, so a failure here never fails the merge.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
url="$("$dir/../pr-url.sh" "${1:-}")" || url=
if [[ ! "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/ ]]; then
  echo "skipped: not a pull request link"
  exit 0
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"

if ! err="$(gh api "repos/$repo/contents/rein.json" 2>&1 >/dev/null)"; then
  if [[ "$err" == *"HTTP 404"* ]]; then
    echo "skipped: not a rein program"
  else
    echo "skipped: rein.json unreadable"
  fi
  exit 0
fi
modules="${REIN_NODE_MODULES:-$HOME/.config/rein/programs/npm/node_modules}"
if [[ ! -d "$modules/program-improvement" ]]; then
  echo "skipped: program-improvement not installed"
  exit 0
fi
if ! command -v claude >/dev/null; then
  echo "skipped: claude not found"
  exit 0
fi

log="$(mktemp "${TMPDIR:-/tmp}/program-improvement.XXXXXX")"
prompt="Step the rein program program-improvement with the input pr=${url} to its end.
Run: rein step --flow program-improvement --input pr=${url} --json
It prints JSON with a kind. For kind=request, do the instruction first, then answer.
rein step is stateless: each call must carry the input and every answer so far. Send them
with --stdin: {\"flow\":\"program-improvement\",\"input\":{\"pr\":\"${url}\"},\"answers\":{...all answers so far, plus the new one}}
piped into rein step --stdin --json. Repeat until kind=done. Then print the final result and stop."
# setsid is not on macOS: there nohup alone keeps the run past the caller.
sid=setsid
command -v setsid >/dev/null || sid=
# Nested claude loses login, so pass the owner's config and token when they exist.
(
  if [[ -d "$HOME/.claude-actions" && -s "$HOME/.claude-actions/oauth-token" ]]; then
    export CLAUDE_CONFIG_DIR="$HOME/.claude-actions"
    CLAUDE_CODE_OAUTH_TOKEN="$(cat "$HOME/.claude-actions/oauth-token")"
    export CLAUDE_CODE_OAUTH_TOKEN
  fi
  exec $sid timeout 2h claude -p "$prompt" --model claude-haiku-5-5 \
    --permission-mode dontAsk --allowedTools Bash Read Write Edit Glob Grep \
    --max-turns 300 --max-budget-usd 10
) >"$log" 2>&1 </dev/null &
pid=$!
# A run that exits at once is not started: confirm the process is alive.
sleep 1
if ! kill -0 "$pid" 2>/dev/null; then
  echo "skipped: claude exited at start, log $log"
  exit 0
fi
echo "started: pid $pid, log $log"
