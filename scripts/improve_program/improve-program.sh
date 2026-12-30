#!/usr/bin/env bash
# After a merge, start program-improvement on the merged pull request, detached,
# so the merge never waits for it. A headless Haiku session steps the program to
# its end. It runs only for a repo with rein.json at its root, and only when
# program-improvement 0.1.2 or later is installed. Older installs lack the guards
# that stop a loop, so they are skipped.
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
# rein list -l rows read: scope, version, name, path, description.
pi_version="$(rein list -l 2>/dev/null | awk '$3 == "program-improvement" { print $2 }')"
if [[ -z "$pi_version" ]]; then
  echo "skipped: program-improvement version unknown"
  exit 0
fi
if [[ "$(printf '%s\n' 0.1.2 "$pi_version" | sort -V | head -n 1)" != 0.1.2 ]]; then
  echo "skipped: program-improvement $pi_version is older than 0.1.2"
  exit 0
fi
if ! command -v claude >/dev/null; then
  echo "skipped: claude not found"
  exit 0
fi

# Run logs stay 7 days: each start deletes the older ones.
runs="$HOME/.cache/program-improvement/runs"
mkdir -p "$runs"
find "$runs" -name '*.log' -mtime +7 -delete
log="$runs/$(date +%Y%m%d-%H%M%S)-$$.log"
# Loop guard: program-improvement skips a title with [program-improvement] and a
# PR that closes a program-improvement issue, so its own work never restarts it.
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
  # Least privilege: only the rein, gh, sh and python3 commands the program runs, and Read.
  exec $sid timeout 2h claude -p "$prompt" --model claude-haiku-5-5 \
    --permission-mode dontAsk \
    --allowedTools 'Bash(rein:*)' 'Bash(gh:*)' 'Bash(sh:*)' 'Bash(python3:*)' Read \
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
