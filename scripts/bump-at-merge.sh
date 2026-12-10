#!/usr/bin/env bash
# Bump the patch version of a PR at merge when the PR does not raise it, so each
# merge to the default branch carries a new version. The bump commit also moves
# the README install pin of the repo to the new version (readme-pin-version.sh),
# so the pin names the tag that the merge makes.
# Usage: bump-at-merge.sh --rule <head-version> <base-version>
#        bump-at-merge.sh <pr-url | owner/repo#N> <checked-sha>
# Rule mode prints one line: none when the head is greater than the base, else
# bump <X.Y.Z> with the base patch plus one. Versions must be plain X.Y.Z.
# PR mode prints one JSON line {"result": ..., "reason": ...} or, when bumped,
# {"result": "bumped", "sha": ..., "reason": "-"}:
#   none: the head has no package.json, or the rule says none.
#   bumped: the version line of the head got the new version; sha is its commit, and
#     reviewed is the checked head it sits on. The commit changes only the version line
#     and the README pin line: any other change is blocked, so the merged head is reviewed
#     except for those lines (see merge-record.sh, Reviewed head).
#   blocked: the head moved, or a read or the commit failed; do not merge.
# The commit goes through the GitHub contents API, which refuses a stale blob
# sha, so it never forces a branch. Exits 2 on bad usage.
set -uo pipefail

usage() {
  echo "usage: bump-at-merge.sh --rule <head-version> <base-version> | <pr-url | owner/repo#N> <checked-sha>" >&2
  exit 2
}
ver_re='^[0-9]+\.[0-9]+\.[0-9]+$'
say() { jq -cn --arg r "$1" --arg w "$2" '{result: $r, reason: $w}'; }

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
trap 'rm -rf "$tmp"' EXIT
# Print a blocked answer, with the first line of the error, and stop.
fail() { say blocked "$1: $(head -n1 "$tmp/err" 2>/dev/null)"; exit 0; }

if ! pr="$(gh pr view "$url" --json baseRefName,headRefName,headRefOid,isCrossRepository 2>"$tmp/err")"; then
  fail "gh pr view failed"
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
if ! base_json="$(read_file "$base_ref")"; then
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

# A repo with CI keeps its merge as before: a bump commit would wait for its checks.
ci="$(bash "$(dirname "$0")/has-ci.sh" "$url" 2>"$tmp/err")"
case "$ci" in
  true) say none "-"; exit 0 ;;
  false) ;;
  *) fail "cannot tell whether the repo has CI" ;;
esac

# Change only the first version line of the head text, then check that the
# JSON now reads the new version; the sed keeps every other byte.
# The top-level version key: two spaces of indent, as npm writes it (a nested "version" is not it).
ln="$(grep -n -m1 -E '^  "version"[[:space:]]*:' "$tmp/head.json" | cut -d: -f1)"
[[ -n "$ln" ]] || { say blocked "the head package.json has no version line"; exit 0; }
old_re="${head_ver//./\\.}"
# Write to a new file and move it: BSD sed (macOS) takes the word after -i
# as a backup suffix, so the GNU form never edits the file there.
cp "$tmp/head.json" "$tmp/head.orig"
sed "${ln}s/\"version\"\([[:space:]]*:[[:space:]]*\)\"${old_re}\"/\"version\"\1\"${new_ver}\"/" "$tmp/head.json" >"$tmp/head.new" &&
  mv "$tmp/head.new" "$tmp/head.json"
if [[ "$(jq -r .version "$tmp/head.json")" != "$new_ver" ]]; then
  say blocked "the version line did not change"
  exit 0
fi

if [[ "$(jq -r .isCrossRepository <<<"$pr")" == true ]]; then
  say blocked "a fork PR cannot take the bump commit"
  exit 0
fi

# The README install pin of this repo moves to the new version in the same commit.
# A README with no pin of the repo, or no README, leaves the pin alone.
pin=none
if readme_json="$(gh api "repos/$owner/$repo/readme?ref=$sha" 2>"$tmp/err")"; then
  rpath="$(jq -r .path <<<"$readme_json")"
  jq -r .content <<<"$readme_json" | base64 -d >"$tmp/readme.md" 2>"$tmp/err" ||
    fail "cannot decode the README"
  cp "$tmp/readme.md" "$tmp/readme.orig"
  pin="$(bash "$(dirname "$0")/readme-pin-version.sh" "$owner/$repo" "$new_ver" "$tmp/readme.md")" ||
    fail "cannot rewrite the README pin"
elif ! grep -q 'HTTP 404' "$tmp/err"; then
  fail "cannot read the README at the head"
fi
# The merged head is this bump commit, never reviewed: it may change only the
# version line, and the README pin line when it moves (one - and one + line each).
changed_lines() { diff "$1" "$2" | grep -c '^[<>]'; }
if [[ "$(changed_lines "$tmp/head.orig" "$tmp/head.json")" -ne 2 ]]; then
  say blocked "the bump would change more than the version line"
  exit 0
fi
if [[ "$pin" == changed && "$(changed_lines "$tmp/readme.orig" "$tmp/readme.md")" -ne 2 ]]; then
  say blocked "the bump would change more than the README pin line"
  exit 0
fi
# One commit on top of the checked head holds both files; the branch moves
# forward only (a PATCH without force), so a branch that moved is refused.
base_tree="$(gh api "repos/$owner/$repo/git/commits/$sha" --jq .tree.sha 2>"$tmp/err")" ||
  fail "cannot read the head tree"
if [[ "$pin" == changed ]]; then
  tree_json="$(jq -n --arg base "$base_tree" --arg rp "$rpath" --rawfile pkg "$tmp/head.json" --rawfile rd "$tmp/readme.md" \
    '{base_tree: $base, tree: [{path: "package.json", mode: "100644", type: "blob", content: $pkg}, {path: $rp, mode: "100644", type: "blob", content: $rd}]}')"
else
  tree_json="$(jq -n --arg base "$base_tree" --rawfile pkg "$tmp/head.json" \
    '{base_tree: $base, tree: [{path: "package.json", mode: "100644", type: "blob", content: $pkg}]}')"
fi
if ! tree="$(gh api -X POST "repos/$owner/$repo/git/trees" --input - <<<"$tree_json" --jq .sha 2>"$tmp/err")" || [[ -z "$tree" ]]; then
  fail "the bump tree failed"
fi
commit_json="$(jq -n --arg m "chore: bump version at merge ($new_ver)" --arg t "$tree" --arg p "$sha" \
  '{message: $m, tree: $t, parents: [$p]}')"
if ! commit="$(gh api -X POST "repos/$owner/$repo/git/commits" --input - <<<"$commit_json" --jq .sha 2>"$tmp/err")" || [[ -z "$commit" ]]; then
  fail "the bump commit failed"
fi
if ! gh api -X PATCH "repos/$owner/$repo/git/refs/heads/$head_ref" -f sha="$commit" -F force=false >/dev/null 2>"$tmp/err"; then
  fail "the branch did not take the bump commit"
fi
parent="$(gh api "repos/$owner/$repo/commits/$commit" --jq '.parents[0].sha' 2>/dev/null)"
if [[ "$parent" != "$sha" ]]; then
  say blocked "the bump commit $commit is not on the checked head $sha"
  exit 0
fi
jq -cn --arg s "$commit" --arg r "$sha" '{result: "bumped", sha: $s, reviewed: $r, reason: "-"}'
