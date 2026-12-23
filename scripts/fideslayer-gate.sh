#!/usr/bin/env bash
# Ask FidesLayer about a merge that runs inside a script, where an agent's merge
# hook sees no `gh pr merge` command.
# Usage: fideslayer-gate.sh <owner/repo> <number> <sha>
# Exits 0 when the merge may go on. Prints why and exits 1 when FidesLayer
# blocks it, or when its check fails. Does nothing without the fideslayer CLI.
set -u

bin="${FIDESLAYER_BIN:-$HOME/.fideslayer/fideslayer}"
[[ -x "$bin" ]] || exit 0

# The hook reads the PR with its own REST fallback, not through cloud-bin/gh.
PATH="${PATH//"$(cd "$(dirname "$0")" && pwd)/cloud-bin:"/}"
event="$(jq -nc --arg command "gh pr merge $2 -R $1 --match-head-commit $3" --arg cwd "$PWD" \
  '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $command},
    cwd: $cwd, session_id: "merge-gated"}')" || { echo "cannot build the FidesLayer event"; exit 1; }
if ! answer="$("$bin" merge check <<<"$event")"; then
  echo "the FidesLayer merge check failed"
  exit 1
fi
[[ -n "$answer" ]] || exit 0

# A warning (FidesLayer could not check) is shown, and the merge goes on.
jq -r '.systemMessage // empty' <<<"$answer" >&2 || { echo "unreadable FidesLayer answer: $answer"; exit 1; }
reason="$(jq -r 'select(.hookSpecificOutput.permissionDecision == "deny")
  | .hookSpecificOutput.permissionDecisionReason | gsub("\n"; " ")' <<<"$answer")"
[[ -z "$reason" ]] && exit 0
echo "$reason"
exit 1
