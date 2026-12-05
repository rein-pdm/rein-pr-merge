#!/usr/bin/env bash
# Fire and forget: after a merge, update every open PR whose base is the
# branch the merged PR went into, when that PR has no conflicts and its author
# is the gh account or a trusted author (own-pr.sh, trusted-author.sh).
# Usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]
# The optional skip list holds PR numbers, separated by commas or spaces. Each
# listed PR is skipped without a read or an update.
# Prints one line, "started: log <path>", and returns at once. The work runs
# detached and writes one line per PR to the log:
#   updated: #N | conflict: #N | skipped: #N listed
#   skipped: #N unknown mergeable | skipped: #N other author | failed: #N <reason>
# then "done: base <branch>", or "failed: error at line N" on an API error.
# A failed update never fails the caller: GitHub refuses a PR with conflicts.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]" >&2
  exit 2
fi
skip="${2:-}"
if [[ -n "$skip" && ! "$skip" =~ ^[0-9]+([ ,]+[0-9]+)*$ ]]; then
  echo "usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]" >&2
  exit 2
fi
if [[ -n "$skip" ]]; then
  read -ra skip_nums <<<"${skip//,/ }"
  # Strip leading zeros so an entry such as "05" matches PR 5.
  for i in "${!skip_nums[@]}"; do skip_nums[$i]=$((10#${skip_nums[$i]})); done
  skip="${skip_nums[*]:-}"
fi

if [[ "${UPDATE_BASE_CHILDREN_WORKER:-}" != 1 ]]; then
  # Logs older than 7 days are removed, so they do not pile up.
  find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'update-base-children.*' -mtime +7 \
    -delete 2>/dev/null || true
  log="$(mktemp "${TMPDIR:-/tmp}/update-base-children.XXXXXX")"
  UPDATE_BASE_CHILDREN_WORKER=1 nohup setsid bash "$0" "$url" "$skip" \
    >"$log" 2>&1 </dev/null &
  echo "started: log $log"
  exit 0
fi

trap 'echo "failed: error at line $LINENO"; exit 1' ERR
wait_s="${UPDATE_BASE_CHILDREN_WAIT:-3}"

[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

if [[ "$(gh api "repos/$repo/pulls/$number" --jq .merged)" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi
base="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"

# Rows are number and base branch, tab-separated; the base is matched here.
rows="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
  --jq '.[] | [.number, .base.ref] | @tsv')"
while IFS=$'\t' read -r child child_base; do
  [[ -n "$child" && "$child_base" == "$base" ]] || continue
  child_url="https://github.com/$repo/pull/$child"
  if [[ " $skip " == *" $child "* ]]; then
    echo "skipped: #$child listed"
    continue
  fi
  # Never push to another account's branch, unless its author is trusted.
  if [[ "$("$dir/own-pr.sh" "$child_url")" != true &&
    "$("$dir/trusted-author.sh" "$child_url" || true)" != true ]]; then
    echo "skipped: #$child other author"
    continue
  fi
  # GitHub computes mergeable after a merge; null means not known yet.
  mergeable=null
  for _ in 1 2 3 4 5; do
    mergeable="$(gh api "repos/$repo/pulls/$child" --jq .mergeable)"
    [[ "$mergeable" == null ]] || break
    sleep "$wait_s"
  done
  if [[ "$mergeable" == null ]]; then
    echo "skipped: #$child unknown mergeable"
    continue
  fi
  if [[ "$mergeable" == false ]]; then
    echo "conflict: #$child"
    continue
  fi
  if err="$(gh api -X PUT "repos/$repo/pulls/$child/update-branch" 2>&1 >/dev/null)"; then
    echo "updated: #$child"
  else
    echo "failed: #$child $(tr '\n' ' ' <<<"$err")"
  fi
done <<<"$rows"
echo "done: base $base"
