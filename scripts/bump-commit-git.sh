#!/usr/bin/env bash
# The git side of bump-at-merge.sh in a Claude Code cloud session, where the
# session proxy refuses GitHub API writes of git data. Sourced by it; uses its
# tmp, owner, repo, sha, base_tip, merge, mtree, x, pin, rpath, cs, cs_path,
# head_ref and message. Errors go to $tmp/err, as the caller reads them.
gitdir="$tmp/git"

bg() { git -C "$gitdir" "$@" 2>"$tmp/err"; }

# The checked head and the base tip, with their history for the merge base.
git_fetch_pair() {
  git init -q --bare "$gitdir" 2>"$tmp/err" &&
    bg fetch -q --no-tags "https://github.com/$owner/$repo.git" "$sha" "$base_tip"
}

git_show() { bg show "$1"; }

# The tree of the base merged into the head; fails on a conflict.
git_merge_tree() {
  local out
  if ! out="$(git -C "$gitdir" merge-tree --write-tree "$sha" "$base_tip" 2>"$tmp/err")"; then
    # Conflicts are listed on stdout; any other failure is on stderr.
    grep -m1 CONFLICT <<<"$out" >>"$tmp/err"
    return 1
  fi
  head -n1 <<<"$out"
}

# Sets commit: the merged tree, else the tree of x, with the new files.
git_bump_commit() {
  local start blob tree
  local parents=(-p "$sha")
  [[ "$merge" == yes ]] && parents+=(-p "$base_tip")
  start="${mtree:-$x}"
  export GIT_INDEX_FILE="$tmp/index"
  bg read-tree "$start" || return 1
  blob="$(bg hash-object -w "$tmp/x.json")" || return 1
  bg update-index --cacheinfo "100644,$blob,package.json" || return 1
  if [[ "$pin" == changed ]]; then
    blob="$(bg hash-object -w "$tmp/readme.md")" || return 1
    bg update-index --cacheinfo "100644,$blob,$rpath" || return 1
  fi
  if [[ "$cs" == yes ]]; then
    blob="$(printf -- '---\n---\n' | bg hash-object -w --stdin)" || return 1
    bg update-index --add --cacheinfo "100644,$blob,$cs_path" || return 1
  fi
  tree="$(bg write-tree)" || return 1
  unset GIT_INDEX_FILE
  commit="$(bg commit-tree "$tree" "${parents[@]}" -m "$message")" || return 1
}

# The lease makes the push a compare-and-swap on the checked head, so a head
# that was deleted or moved is refused. commit has sha as its first parent, so
# the push never drops a commit.
git_push_head() {
  bg push -q --force-with-lease="refs/heads/$head_ref:$sha" "https://github.com/$owner/$repo.git" "$commit:refs/heads/$head_ref"
}
