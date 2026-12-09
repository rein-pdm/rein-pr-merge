#!/usr/bin/env bash
# Install the pr-merge release that an earlier run deferred. The release script
# defers a self-release, because an install inside the run makes the run's next
# answer fail with "the program changed". Run this after that run has ended.
# Usage: install-pending.sh
# Prints the release script's lines. Prints nothing pending when no release
# waits. The pending record is removed only after a released last line.
# Exits with the release script's exit code.
dir="$(cd "$(dirname "$0")" && pwd)"
state="${PR_MERGE_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/pr-merge}"
pending="$state/pending-install"
if [[ ! -s "$pending" ]]; then
  echo "nothing pending"
  exit 0
fi
pr="$(cat "$pending")"
out="$(RELEASE_INSTALL_NOW=1 bash "$dir/release-rein-program.sh" "$pr" 2>&1)"
code=$?
printf '%s\n' "$out"
if [[ $code -eq 0 && "$(tail -n 1 <<<"$out")" == released:* ]]; then
  rm -f "$pending"
fi
exit $code
