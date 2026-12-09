#!/usr/bin/env bash
# Remove the one worktree of a local clone whose checked-out branch is the head
# branch of a merged PR, only when it is clean. Every other worktree stays,
# even a clean one: it may belong to a live session.
# Usage: remove-merged-worktree.sh <pr-url | owner/repo#N> [clone-path]
# The clone defaults to $CODE_ROOT/<owner>/<repo> (CODE_ROOT=~/dev/git/github).
# Prints one line: removed <path> | dirty <path> | kept <path>: <files or submodule> |
# in use <path> | none | no clone <path>. A worktree that a running process has
# as its working directory is in use (a live session), and stays.
# A fork head is never matched: a local branch of the same name is not it.
# Git-ignored files are removed with the worktree, so the worktree stays when any
# ignored path is not build output (target, node_modules, dist, build, .next,
# .turbo, __pycache__, coverage); kept prints those paths, such as .env.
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
if ! status="$(git -C "$path" status --porcelain --ignored)"; then
  echo "failed: cannot read the status of $path" >&2
  exit 1
fi
if [[ -n "$(grep -v '^!! ' <<<"$status")" ]]; then
  echo "dirty $path"
  exit 0
fi
# Ignored build output goes with the worktree; any other ignored path keeps it.
kept=""
while IFS= read -r line; do
  entry="${line#'!! '}"
  entry="${entry%/}"
  case " target node_modules dist build .next .turbo __pycache__ coverage " in
    *" ${entry##*/} "*) ;;
    *) kept="${kept:+$kept, }$entry" ;;
  esac
done < <(grep '^!! ' <<<"$status")
if [[ -n "$kept" ]]; then
  echo "kept $path: $kept"
  exit 0
fi
# git refuses to remove a worktree that holds a submodule, even a clean one, so
# it is kept with a message: the run never fails on it.
if git -C "$path" ls-files -s | awk '$1 == 160000 { found = 1 } END { exit !found }'; then
  echo "kept $path: submodule"
  exit 0
fi
# The working directory of each process: /proc on Linux, lsof on macOS (no /proc).
cwds() {
  if [[ -d /proc/self ]]; then
    local cwd
    for cwd in /proc/[0-9]*/cwd; do readlink "$cwd" 2>/dev/null; done
  else
    lsof -w -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'
  fi
}
while IFS= read -r t; do
  if [[ "$t" == "$path" || "$t" == "$path"/* ]]; then
    echo "in use $path"
    exit 0
  fi
done < <(cwds)
git -C "$clone" worktree remove "$path" || exit 1
echo "removed $path"
