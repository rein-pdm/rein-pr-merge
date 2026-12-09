#!/usr/bin/env bash
# Remove the one worktree whose checked-out branch is the head branch of a merged
# PR, only when it is clean. Every other worktree stays, even a clean one: it may
# belong to a live session.
# Usage: remove-merged-worktree.sh <pr-url | owner/repo#N> [clone-path]
# The clones searched: the clone-path or $CODE_ROOT/<owner>/<repo> (CODE_ROOT=~/dev/git/github),
# trusted as given, then every other clone that a worktree under $WORKTREE_ROOT (default
# ~/dev/git/worktrees) links to, only when its origin is this repo. Any of them can lose the worktree.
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
wt_root="${WORKTREE_ROOT:-$HOME/dev/git/worktrees}"
default="${2:-$root/$repo}"
clones=()
if git -C "$default" rev-parse --git-dir >/dev/null 2>&1; then
  clones+=("$default")
elif [[ -n "${2:-}" ]]; then
  echo "no clone $default"
  exit 0
fi
# A worktree links to the clone that owns it: add that clone when its origin is this repo.
while IFS= read -r f; do
  common="$(cd "$(dirname "$f")" 2>/dev/null && git rev-parse --git-common-dir 2>/dev/null)" || continue
  # A bare mirror has no .git directory: its common dir is not a clone's .git, so it is skipped.
  other="$(cd "$(dirname "$f")" && cd "$common" && pwd -P)" || continue
  [[ "$(basename "$other")" == .git ]] || continue
  other="$(dirname "$other")"
  origin_url="$(git -C "$other" remote get-url origin 2>/dev/null)" || continue
  # GitHub names are case-insensitive.
  origin_url="$(printf %s "$origin_url" | tr '[:upper:]' '[:lower:]')"
  lower_repo="$(printf %s "$repo" | tr '[:upper:]' '[:lower:]')"
  case "$origin_url" in
    "git@github.com:$lower_repo" | "git@github.com:$lower_repo.git" | \
    "https://github.com/$lower_repo" | "https://github.com/$lower_repo.git" | \
    "ssh://git@github.com/$lower_repo" | "ssh://git@github.com/$lower_repo.git")
      clones+=("$other") ;;
  esac
done < <(find "$wt_root" -mindepth 2 -maxdepth 3 -name .git -type f 2>/dev/null)
if [[ ${#clones[@]} -eq 0 ]]; then
  echo "no clone $default"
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
path=""
owning_clone=""
for clone in "${clones[@]}"; do
  main="$(git -C "$clone" worktree list --porcelain | sed -n '1s/^worktree //p')" || exit 1
  list="$(git -C "$clone" worktree list --porcelain)" || exit 1
  cur=""
  found=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) cur="${line#worktree }" ;;
      "branch refs/heads/$head") found="$cur" ;;
    esac
  done <<<"$list"
  # The main checkout is never removed, even on the merged branch.
  if [[ -n "$found" && "$found" != "$main" ]]; then
    path="$found"
    owning_clone="$clone"
    break
  fi
done
if [[ -z "$path" ]]; then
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
  # Only a top-level entry counts: config/build or build/x/.env is not build output.
  case " target node_modules dist build .next .turbo __pycache__ coverage " in
    *" $entry "*) ;;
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
git -C "$owning_clone" worktree remove "$path" || exit 1
echo "removed $path"
