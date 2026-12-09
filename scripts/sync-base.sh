#!/usr/bin/env bash
# Make the PR branch hold the current head of its base before the merge, so a
# change that landed in parallel (two new migrations with one version) meets
# this PR's checks on a head that has it. The update itself is pr-handling's
# update-branch.sh. Usage: sync-base.sh <pr-url | owner/repo#N>
# Prints one JSON line {"result": ..., "reason": ...}:
#   up_to_date: the branch held the base head already; merge at its head.
#   updated: the branch got the base head; its checks must run again.
#   skipped: the branch cannot be updated (fork, long-lived head such as a
#     promotion, no push right); merge at its head as before.
#   blocked: a conflict with the base, or the update failed; do not merge.
# Exits 1 with no output when pr-handling is not installed; 2 on bad usage.
set -uo pipefail

pr_handling="$(readlink -f "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}" 2>/dev/null || printf %s "${REIN_PR_HANDLING_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-handling}")"
if [[ ! -f "$pr_handling/scripts/update-branch.sh" ]]; then
  echo "sync-base.sh: pr-handling is not installed at $pr_handling" >&2
  exit 1
fi
[[ -n "${1:-}" ]] || { echo "usage: sync-base.sh <pr-url | owner/repo#N>" >&2; exit 2; }

say() { jq -cn --arg r "$1" --arg w "$2" '{result: $r, reason: $w}'; }
err="$(mktemp)" || exit 1
trap 'rm -f "$err"' EXIT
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
