#!/usr/bin/env bash
# Remove the one worktree of a local clone whose checked-out branch is the head
# branch of a merged PR, only when it is clean. Every other worktree stays,
# even a clean one: it may belong to a live session.
# Usage: remove-merged-worktree.sh <pr-url | owner/repo#N> [clone-path]
# The clone defaults to $CODE_ROOT/<owner>/<repo> (CODE_ROOT=~/dev/git/github).
# Prints one line: removed <path> | dirty <path> | in use <path> | none |
# no clone <path>. A worktree that a running process has as its working
# directory is in use (a live session), and stays.
# A fork head is never matched: a local branch of the same name is not it.
# Git-ignored files (such as build output in target/) do not count as dirty: the
# worktree removal deletes them with it.
# A bad ref exits 2. A failed read exits 1 with nothing removed.
set -uo pipefail
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: remove-merged-worktree.sh <pr-url | owner/repo#N> [clone-path]" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%%/pull/*}"
root="${CODE_ROOT:-$HOME/dev/git/github}"
clone="${2:-$root/$repo}"
if ! git -C "$clone" rev-parse --git-dir >/dev/null 2>&1; then
  echo "no clone $clone"
  exit 0
fi
pr="$(gh pr view "$url" --json state,isCrossRepository,headRefName \
  --jq '"\(.state) \(.isCrossRepository) \(.headRefName)"')" || exit 1
state="${pr%% *}"
rest="${pr#* }"
fork="${rest%% *}"
head="${rest#* }"
if [[ "$state" != MERGED || "$fork" != false || -z "$head" ]]; then
  echo none
  exit 0
fi
main="$(git -C "$clone" worktree list --porcelain | sed -n '1s/^worktree //p')" || exit 1
list="$(git -C "$clone" worktree list --porcelain)" || exit 1
path=""
cur=""
while IFS= read -r line; do
  case "$line" in
    "worktree "*) cur="${line#worktree }" ;;
    "branch refs/heads/$head") path="$cur" ;;
  esac
done <<<"$list"
# The main checkout is never removed, even on the merged branch.
if [[ -z "$path" || "$path" == "$main" ]]; then
  echo none
  exit 0
fi
if ! status="$(git -C "$path" status --porcelain)"; then
  echo "failed: cannot read the status of $path" >&2
  exit 1
fi
if [[ -n "$status" ]]; then
  echo "dirty $path"
  exit 0
fi
# shortcut: reads /proc, so only Linux sees a live session; add lsof for macOS.
for cwd in /proc/[0-9]*/cwd; do
  t="$(readlink "$cwd" 2>/dev/null)" || continue
  if [[ "$t" == "$path" || "$t" == "$path"/* ]]; then
    echo "in use $path"
    exit 0
  fi
done
git -C "$clone" worktree remove "$path" || exit 1
echo "removed $path"
