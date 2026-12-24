#!/usr/bin/env bash
# Bump the patch version of a PR at merge when the PR does not raise it, so each
# merge to the default branch carries a new version. The bump commit also moves
# the README install pin of the repo to the new version (readme-pin-version.sh),
# so the pin names the tag that the merge makes.
# When the base changed package.json or the README since the merge base and the
# head is behind or diverged, the base comes in first: the bump commit gets the
# base tip as a second parent (a diverged head merges the base in a temp ref).
# Usage: bump-at-merge.sh --rule <head-version> <base-version>
#        bump-at-merge.sh <pr-url | owner/repo#N> <checked-sha>
# Rule mode prints one line: none when the head is greater than the base, else
# bump <X.Y.Z> with the base patch plus one. Versions must be plain X.Y.Z.
# PR mode prints one JSON line {"result": ..., "reason": ...} or, when bumped,
# {"result": "bumped" | "bumped_wait", "sha": ..., "reason": "-"}:
#   none: the head has no package.json, or the rule says none.
#   bumped: the version line of the bumped tree got the new version; sha is its commit.
#     A commit based on the checked head changes only that version line, the README
#     pin line and, in a repo with a .changeset/ directory, adds an empty changeset.
#     A merge-mode bump, with two parents, fails that check: merge-record.sh
#     then names it unreviewed. merge-record.sh checks the files by content.
#     shortcut: merge-record.sh does not know the changeset, so a bump in a .changeset/ repo may be named unreviewed, upgrade when merge-record.sh allows an empty changeset.
#   bumped_wait: the same bump in a repo with CI; the new head must pass its checks
#     before it merges, so the caller merges nothing now.
#   blocked: the PR is not open, the head moved, the base moved, a read or the commit failed, or the
#   base conflicts with the head; do not merge. Its reason ends with a run code
#   (CLAUDE_CODE_SESSION_ID, else time-pid).
# In a Claude Code cloud session (CLAUDE_CODE_REMOTE=true) the GitHub API takes no
# git data writes, so git makes the same commit and pushes it (bump-commit-git.sh).
# The PR reads there need a gh that answers over REST (rein-pr-handling installs one).
# The base tip is read once and used for the whole run. The head moves only by a
# PATCH without force, so a branch that moved is refused. Exits 2 on bad usage.
# Known limit (not fixed): the base can move after its last check and before the
# PATCH; the head then stays behind the newer base, and merge-gated and GitHub decide.
set -uo pipefail

usage() {
  echo "usage: bump-at-merge.sh --rule <head-version> <base-version> | <pr-url | owner/repo#N> <checked-sha>" >&2
  exit 2
}
ver_re='^[0-9]+\.[0-9]+\.[0-9]+$'
run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
say() {
  local why="$2"
  [[ "$1" != blocked ]] || why="$why (run $run_code)"
  jq -cn --arg r "$1" --arg w "$why" '{result: $r, reason: $w}'
}

# Prints none or bump <X.Y.Z>; returns 1 when a version is not plain X.Y.Z.
rule() {
  [[ "$1" =~ $ver_re && "$2" =~ $ver_re ]] || return 1
  if [[ "$1" != "$2" && "$(printf '%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]; then
    echo none
    return 0
  fi
  local x y z
  IFS=. read -r x y z <<<"$2"
  echo "bump $x.$y.$((10#$z + 1))"
}

if [[ "${1:-}" == --rule ]]; then
  [[ $# -eq 3 ]] || usage
  rule "$2" "$3" || usage
  exit 0
fi

[[ $# -eq 2 ]] || usage
[[ "$2" =~ ^[0-9a-f]{40}$ ]] || usage
url="$(bash "$(dirname "$0")/pr-url.sh" "$1")" || usage
[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/ ]]
owner="${BASH_REMATCH[1]}" repo="${BASH_REMATCH[2]}"
sha="$2"

tmp="$(mktemp -d)" || exit 1
# The temp ref of a diverged merge is removed on every exit.
tmpref=""
trap 'rm -rf "$tmp"; [[ -z "$tmpref" ]] || gh api -X DELETE "repos/$owner/$repo/git/refs/heads/$tmpref" >/dev/null 2>&1' EXIT
# Print a blocked answer, with the first line of the error, and stop.
fail() { say blocked "$1: $(head -n1 "$tmp/err" 2>/dev/null)"; exit 0; }
# The same for a git step of the cloud path: $1 what happened, $2 what to do.
# git names the remote on its first line, so take the lines that name the cause.
git_fail() {
  local why
  why="$({ grep -m1 '^ ! \[' "$tmp/err"; grep -m2 -E '^(remote|error|fatal):|^CONFLICT' "$tmp/err"; } | tr -s '[:space:]' ' ')"
  [[ -n "$why" ]] || why="$(head -n1 "$tmp/err" 2>/dev/null)"
  why="${why% }"
  say blocked "$1, so nothing was merged. $2. git said: ${why# }"
  exit 0
}

if ! pr="$(gh pr view "$url" --json state,baseRefName,headRefName,headRefOid,isCrossRepository 2>"$tmp/err")"; then
  fail "gh pr view failed"
fi
if [[ "$(jq -r .state <<<"$pr")" != OPEN ]]; then
  say blocked "the PR is not open"
  exit 0
fi
base_ref="$(jq -r .baseRefName <<<"$pr")"
head_ref="$(jq -r .headRefName <<<"$pr")"
# Only the default branch takes a merge (merge-gated.sh): another base is left to it.
default_ref="$(gh repo view "$owner/$repo" --json defaultBranchRef --jq .defaultBranchRef.name 2>"$tmp/err")" || fail "cannot read the default branch"
if [[ "$base_ref" != "$default_ref" ]]; then
  say none "-"
  exit 0
fi
if [[ "$(jq -r .headRefOid <<<"$pr")" != "$sha" ]]; then
  say blocked "head moved"
  exit 0
fi

# Read package.json at a ref: the JSON answer of the contents API.
read_file() { gh api "repos/$owner/$repo/contents/package.json?ref=$1" 2>"$tmp/err"; }
if ! head_json="$(read_file "$sha")"; then
  if grep -q 'HTTP 404' "$tmp/err"; then
    say none "-"
    exit 0
  fi
  fail "cannot read package.json at the head"
fi
base_tip="$(gh api "repos/$owner/$repo/git/ref/heads/$base_ref" --jq .object.sha 2>"$tmp/err")" || fail "cannot read the base tip"
if ! base_json="$(read_file "$base_tip")"; then
  if grep -q 'HTTP 404' "$tmp/err"; then
    say none "-"
    exit 0
  fi
  fail "cannot read package.json at the base"
fi

jq -r .content <<<"$base_json" | base64 -d >"$tmp/base.json" 2>"$tmp/err" || fail "cannot decode the base package.json"
jq -r .content <<<"$head_json" | base64 -d >"$tmp/head.json" 2>"$tmp/err" || fail "cannot decode the head package.json"
base_ver="$(jq -r .version "$tmp/base.json" 2>"$tmp/err")" || fail "base package.json is not JSON"
head_ver="$(jq -r .version "$tmp/head.json" 2>"$tmp/err")" || fail "head package.json is not JSON"

# A version that is not plain X.Y.Z is left alone: the merge goes as before.
decision="$(rule "$head_ver" "$base_ver")" || { say none "-"; exit 0; }
if [[ "$decision" == none ]]; then
  say none "-"
  exit 0
fi
new_ver="${decision#bump }"

# A repo with CI gets the bump commit too, and answers bumped_wait: the new head
# must pass its checks before it merges.
ci="$(bash "$(dirname "$0")/has-ci.sh" "$url" 2>"$tmp/err")"
case "$ci" in
  true) bumped_word=bumped_wait ;;
  false) bumped_word=bumped ;;
  *) fail "cannot tell whether the repo has CI" ;;
esac

if [[ "$(jq -r .isCrossRepository <<<"$pr")" == true ]]; then
  say blocked "a fork PR cannot take the bump commit"
  exit 0
fi

# Compare the head with the base tip. The base comes in first only when it is
# ahead or diverged and changed package.json or the README (a capped list counts).
cmp="$(gh api "repos/$owner/$repo/compare/$sha...$base_tip" 2>"$tmp/err")" || fail "cannot compare the head with the base"
merge=no
case "$(jq -r .status <<<"$cmp")" in
  ahead|diverged)
    rpath=""
    if rj="$(gh api "repos/$owner/$repo/readme?ref=$base_tip" 2>"$tmp/err")"; then
      rpath="$(jq -r .path <<<"$rj")"
    elif ! grep -q 'HTTP 404' "$tmp/err"; then
      fail "cannot read the README at the base"
    fi
    if jq -e --arg rp "$rpath" '((.files // []) | length) >= 300 or any((.files // [])[]; .filename == "package.json" or ($rp != "" and .filename == $rp))' <<<"$cmp" >/dev/null; then
      merge=yes
    fi
    ;;
esac

# x is the commit the bump starts from: the head, or the base tip with the merge.
x="$sha"
cloud=no
[[ "${CLAUDE_CODE_REMOTE:-}" == true ]] && cloud=yes
# mtree is the merged tree that git made: a cloud session with a diverged head.
mtree=""
if [[ "$cloud" == yes ]]; then
  . "$(dirname "$0")/bump-commit-git.sh"
  git_fetch_pair || git_fail "git could not fetch the branch and its base" "Check the network and the access to the repo, then run the merge again"
fi
if [[ "$merge" == yes ]]; then
  x="$base_tip"
  if [[ "$(jq -r .status <<<"$cmp")" == diverged && "$cloud" == yes ]]; then
    x="$sha"
    if ! mtree="$(git_merge_tree)"; then
      git_fail "git could not merge the base into the branch" "Merge the base into the branch, fix any conflict, push, then run the merge again"
    fi
  elif [[ "$(jq -r .status <<<"$cmp")" == diverged ]]; then
    # The merge runs in a temp ref, so the head moves only at the bump commit.
    tmpref="bump-tmp/${url##*/}"
    gh api -X DELETE "repos/$owner/$repo/git/refs/heads/$tmpref" >/dev/null 2>&1
    gh api -X POST "repos/$owner/$repo/git/refs" -f ref="refs/heads/$tmpref" -f sha="$sha" >/dev/null 2>"$tmp/err" ||
      fail "cannot make the temp ref"
    merge_json="$(jq -n --arg b "$tmpref" --arg h "$base_tip" '{base: $b, head: $h}')"
    if ! x="$(gh api -X POST "repos/$owner/$repo/merges" --input - <<<"$merge_json" --jq .sha 2>"$tmp/err")" || [[ -z "$x" ]]; then
      say blocked "the base conflicts with the branch: $(head -n1 "$tmp/err")"
      exit 0
    fi
  fi
fi

# The version is edited in the package.json of x; its current value may differ from the head.
x_json="$head_json"
if [[ "$x" != "$sha" ]]; then
  x_json="$(read_file "$x")" || fail "cannot read package.json at the merge"
fi
if [[ -n "$mtree" ]]; then
  git_show "$mtree:package.json" >"$tmp/x.json" ||
    git_fail "git could not read package.json of the merged branch" "Check that the branch keeps package.json, then run the merge again"
else
  jq -r .content <<<"$x_json" | base64 -d >"$tmp/x.json" 2>"$tmp/err" || fail "cannot decode package.json"
fi
cur_ver="$(jq -r .version "$tmp/x.json" 2>"$tmp/err")" || fail "package.json is not JSON"
# Change only the first version line of the text, then check that the JSON now
# reads the new version; the sed keeps every other byte.
ln="$(grep -n -m1 -E '^[[:space:]]*"version"[[:space:]]*:' "$tmp/x.json" | cut -d: -f1)"
[[ -n "$ln" ]] || { say blocked "the package.json has no version line"; exit 0; }
old_re="${cur_ver//./\\.}"
# Write to a new file and move it: BSD sed (macOS) takes the word after -i
# as a backup suffix, so the GNU form never edits the file there.
sed "${ln}s/\"version\"\([[:space:]]*:[[:space:]]*\)\"${old_re}\"/\"version\"\1\"${new_ver}\"/" "$tmp/x.json" >"$tmp/x.new" &&
  mv "$tmp/x.new" "$tmp/x.json"
if [[ "$(jq -r .version "$tmp/x.json")" != "$new_ver" ]]; then
  say blocked "the version line did not change"
  exit 0
fi

# The README install pin of this repo moves to the new version in the same commit.
# A README with no pin of the repo, or no README, leaves the pin alone.
pin=none
if readme_json="$(gh api "repos/$owner/$repo/readme?ref=$x" 2>"$tmp/err")"; then
  rpath="$(jq -r .path <<<"$readme_json")"
  if [[ -n "$mtree" ]]; then
    git_show "$mtree:$rpath" >"$tmp/readme.md" ||
      git_fail "git could not read the README of the merged branch" "Check that the branch keeps the README, then run the merge again"
  else
    jq -r .content <<<"$readme_json" | base64 -d >"$tmp/readme.md" 2>"$tmp/err" ||
      fail "cannot decode the README"
  fi
  pin="$(bash "$(dirname "$0")/readme-pin-version.sh" "$owner/$repo" "$new_ver" "$tmp/readme.md")" ||
    fail "cannot rewrite the README pin"
elif ! grep -q 'HTTP 404' "$tmp/err"; then
  fail "cannot read the README at the bump base"
fi

# A base that moved since the start leaves the head as it was.
if [[ "$merge" == yes ]]; then
  now="$(gh api "repos/$owner/$repo/git/ref/heads/$base_ref" --jq .object.sha 2>"$tmp/err")" || fail "cannot read the base tip"
  if [[ "$now" != "$base_tip" ]]; then
    say blocked "the base moved"
    exit 0
  fi
fi

# changeset-check needs a .changeset/*.md in a commit that changes source, so a repo
# with a .changeset/ directory gets an empty changeset (the file `changeset add --empty` writes).
cs=no
if gh api "repos/$owner/$repo/contents/.changeset?ref=$x" >/dev/null 2>"$tmp/err"; then
  cs=yes
elif ! grep -q 'HTTP 404' "$tmp/err"; then
  say blocked "cannot read the .changeset directory, so nothing was merged. Check that the token can read the repo, then run the merge again. gh said: $(head -n1 "$tmp/err")"
  exit 0
fi
cs_path=".changeset/bump-${new_ver//./-}.md"
message="chore: bump version at merge ($new_ver)"
# One commit on top of the checked head holds both files; with the merge it also
# has the base tip as a second parent.
if [[ "$cloud" == yes ]]; then
  git_bump_commit || git_fail "git could not make the version bump commit" "Fix what git reports, then run the merge again"
else
  base_tree="$(gh api "repos/$owner/$repo/git/commits/$x" --jq .tree.sha 2>"$tmp/err")" ||
    fail "cannot read the tree to bump"
  tree_json="$(jq -n --arg base "$base_tree" --rawfile pkg "$tmp/x.json" \
  '{base_tree: $base, tree: [{path: "package.json", mode: "100644", type: "blob", content: $pkg}]}')"
  if [[ "$pin" == changed ]]; then
    tree_json="$(jq --arg rp "$rpath" --rawfile rd "$tmp/readme.md" \
    '.tree += [{path: $rp, mode: "100644", type: "blob", content: $rd}]' <<<"$tree_json")"
  fi
  if [[ "$cs" == yes ]]; then
    tree_json="$(jq --arg p "$cs_path" \
    '.tree += [{path: $p, mode: "100644", type: "blob", content: "---\n---\n"}]' <<<"$tree_json")"
  fi
  if ! tree="$(gh api -X POST "repos/$owner/$repo/git/trees" --input - <<<"$tree_json" --jq .sha 2>"$tmp/err")" || [[ -z "$tree" ]]; then
    fail "the bump tree failed"
  fi
  commit_json="$(jq -n --arg m "$message" --arg t "$tree" --arg p "$sha" --arg b "$base_tip" --arg merge "$merge" \
    '{message: $m, tree: $t, parents: ([$p] + (if $merge == "yes" then [$b] else [] end))}')"
  if ! commit="$(gh api -X POST "repos/$owner/$repo/git/commits" --input - <<<"$commit_json" --jq .sha 2>"$tmp/err")" || [[ -z "$commit" ]]; then
    fail "the bump commit failed"
  fi
fi
# The PR is read again right before the PATCH: a PR that merged or a head that moved stays as it is.
if ! now="$(gh pr view "$url" --json state,headRefOid 2>"$tmp/err")"; then
  fail "gh pr view failed"
fi
if [[ "$(jq -r .state <<<"$now")" != OPEN ]]; then
  if [[ "$(jq -r .state <<<"$now")" == MERGED ]]; then say blocked "the PR is merged"; else say blocked "the PR is not open"; fi
  exit 0
fi
if [[ "$(jq -r .headRefOid <<<"$now")" != "$sha" ]]; then
  say blocked "head moved"
  exit 0
fi
if [[ "$cloud" == yes ]]; then
  git_push_head || git_fail "the branch did not take the bump commit" "Check that the branch did not move and that no rule or hook refuses the push, then run the merge again"
elif ! gh api -X PATCH "repos/$owner/$repo/git/refs/heads/$head_ref" -f sha="$commit" -F force=false >/dev/null 2>"$tmp/err"; then
  fail "the branch did not take the bump commit"
fi
# The parents must be the checked head, then the base tip when the base came in.
parents="$(gh api "repos/$owner/$repo/commits/$commit" --jq '.parents[].sha' 2>/dev/null)"
want="$sha"
[[ "$merge" == yes ]] && want="$sha"$'\n'"$base_tip"
if [[ "$parents" != "$want" ]]; then
  say blocked "the bump commit $commit has the wrong parents"
  exit 0
fi
jq -cn --arg r "$bumped_word" --arg s "$commit" '{result: $r, sha: $s, reason: "-"}'
