#!/usr/bin/env bash
# Make the PR branch hold the current head of its base before the merge, so a
# change that landed in parallel (two new migrations with one version) meets
# this PR's checks on a head that has it. The rule: sync only on conflict.
# pr-sync's needs-sync.sh decides first; update the branch only when it prints
# sync (GitHub reports the branch dirty or behind). The update itself is
# pr-handling's update-branch.sh. Fallback: when needs-sync.sh is missing or not
# executable, skip that check and run update-branch.sh as before, so a missing
# pr-sync never blocks a merge. Usage: sync-base.sh <pr-url | owner/repo#N>
# Prints one JSON line {"result": ..., "reason": ...}:
#   up_to_date: no sync needed (needs-sync.sh printed current), or the branch
#     held the base head already; merge at its head.
#   updated: the branch got the base head; its checks must run again.
#   skipped: the branch cannot be updated (fork, long-lived head such as a
#     promotion, no push right); merge at its head as before.
#   blocked: a conflict with the base, or the update failed; do not merge.
# Exits 1 with no output when pr-handling is not installed; 2 on bad usage.
set -uo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
pr_handling="$(readlink -f "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}" 2>/dev/null || printf %s "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}")"
pr_sync="${REIN_PR_SYNC_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-sync}"
if [[ ! -f "$pr_handling/scripts/update-branch.sh" ]]; then
  echo "sync-base.sh: pr-handling is not installed at $pr_handling" >&2
  exit 1
fi
[[ -n "${1:-}" ]] || { echo "usage: sync-base.sh <pr-url | owner/repo#N>" >&2; exit 2; }

say() { jq -cn --arg r "$1" --arg w "$2" '{result: $r, reason: $w}'; }
err="$(mktemp)" || exit 1
trap 'rm -f "$err"' EXIT
needs_sync="$pr_sync/scripts/needs-sync.sh"
if [[ -x "$needs_sync" ]]; then
  sync_state="$(bash "$needs_sync" "$1" 2>"$err")"
  sync_status=$?
else
  echo "sync-base.sh: pr-sync is missing at $pr_sync; updating without its check" >&2
  sync_state=sync
  sync_status=0
fi
cat "$err" >&2
if [[ $sync_status -ne 0 ]]; then
  say blocked "needs-sync.sh failed: $(tr '\n' ' ' <"$err")"
  exit 0
fi
case "$sync_state" in
  current) say up_to_date "-"; exit 0 ;;
  sync) ;;
  *) say blocked "needs-sync.sh answered: $sync_state"; exit 0 ;;
esac
word="$(bash "$pr_handling/scripts/update-branch.sh" "$1" 2>"$err")"
status=$?
cat "$err" >&2
if [[ $status -ne 0 ]]; then
  say blocked "update-branch.sh failed: $word $(tr '\n' ' ' <"$err")"
  exit 0
fi
case "$word" in
  up_to_date) say up_to_date "-" ;;
  updated) say updated "-" ;;
  skipped) say skipped "-" ;;
  conflict) say blocked "the branch conflicts with its base" ;;
  *) say blocked "update-branch.sh answered: $word" ;;
esac
