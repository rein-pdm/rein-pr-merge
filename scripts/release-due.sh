#!/usr/bin/env bash
# The due release of a repo whose release workflow takes the version from the
# tag, and whose merge added notes under ## [Unreleased] with no version.
# Usage: release-due.sh notes < CHANGELOG.md
#          Prints the ## [Unreleased] section.
#        release-due.sh next <latest X.Y.Z> < CHANGELOG.md
#          Prints the next version, or nothing when that section has no entry.
#        release-due.sh open <merged-pr-url | owner/repo#N> <vX.Y.Z>
#          Opens the release PR. It adds the heading ## [X.Y.Z] - <date> under
#          ## [Unreleased], and nothing else. The merge of that PR makes the tag
#          (release-rein-program.sh), and the tag publishes. One last line:
#            opened: <url>   the PR, new or already open (head release/v*)
#            failed: <what>. <next step> [Error: <error>.] Run code: <code>
#                            no release PR is open; exit 1
# The bump follows semver, as cargo and npm read it. A breaking entry or heading
# (it says "Breaking" or "BREAKING", starts with "breaking", or is ### Removed) raises the major version, or the minor
# version below 1.0.0. An ### Added section raises the minor version, or the
# patch version below 1.0.0. Any other change raises the patch version.
set -Eeuo pipefail

run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
usage() {
  echo "usage: release-due.sh notes | next <latest X.Y.Z> | open <pr-url | owner/repo#N> <vX.Y.Z>. Run code: $run_code" >&2
  exit 2
}

# Reads a changelog on stdin.
notes() {
  tr -d '\r' | awk '
    /^## \[/ { on = ($0 ~ /^## \[Unreleased\]/); next }
    on && /^\[[^]]+\]: / { next }
    on'
}

next_version() {
  local text level major minor patch
  text="$(notes)"
  if [[ ! "${1:-}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    usage
  fi
  major=$((10#${BASH_REMATCH[1]}))
  minor=$((10#${BASH_REMATCH[2]}))
  patch=$((10#${BASH_REMATCH[3]}))
  # Headings alone are no change.
  grep -qvE '^[[:space:]]*(#+ .*)?$' <<<"$text" || return 0

  level=patch
  if grep -qE '^### Added' <<<"$text"; then level=minor; fi
  # When unclear, the higher version: one that is too low breaks users.
  if grep -qE '^### Removed|(^|[^[:alnum:]-])(Breaking|BREAKING)([^[:alnum:]]|$)' <<<"$text" ||
    grep -qiE '^[[:space:]]*[-*+] +[*_`(]*(a +)?breaking([^[:alnum:]]|$)' <<<"$text"; then
    level=major
  fi
  if [[ "$major" == 0 ]]; then
    if [[ "$level" == major ]]; then level=minor; else level=patch; fi
  fi
  case "$level" in
    major) echo "$((major + 1)).0.0" ;;
    minor) echo "$major.$((minor + 1)).0" ;;
    patch) echo "$major.$minor.$((patch + 1))" ;;
  esac
}

case "${1:-}" in
  notes) notes; exit 0 ;;
  next) next_version "${2:-}"; exit 0 ;;
  open) ;;
  *) usage ;;
esac

errs="$(mktemp)"
trap 'rm -f "$errs" "$errs.new"' EXIT
# fail <what> [<next step>]: the one text of every failure.
fail() {
  trap - ERR
  local what="$1" cause next
  shift
  next="${*:-Run pr-merge again on the merged pull request.}"
  cause="$(tr '\n' ' ' <"$errs")"
  echo "failed: could not $what. The merge stands, and no release was made." \
    "$next" \
    "${cause:+Error: $cause. }Run code: $run_code"
  exit 1
}
stopped() {
  [[ -s "$errs" ]] || printf 'see the output above' >"$errs"
  fail "finish line $1 of release-due.sh"
}
trap 'stopped "$LINENO"' ERR

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${2:-}")" || [[ ! "${3:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  usage
fi
tag="$3"
version="${3#v}"
repo="$(cut -d/ -f4,5 <<<"$url")"
number="${url##*/}"
branch="release/$tag"

default="$(gh api "repos/$repo" --jq .default_branch 2>"$errs")" || fail "read $repo"
# One release PR at a time, of a branch in this repo. An open one is used when
# its version is not below the wanted one: the release step takes no lower one.
open="$(gh api "repos/$repo/pulls?state=open&per_page=100" --paginate --jq '
  .[] | select(.head.repo.full_name == .base.repo.full_name)
  | select(.head.ref | test("^release/v[0-9]+[.][0-9]+[.][0-9]+$"))
  | "\(.base.ref) \(.head.ref) \(.html_url)"' 2>"$errs")" || fail "list the open pull requests"
# Only a merge into the default branch makes the tag.
open="$(sed -n "s#^$default ##p" <<<"$open")"
if [[ -n "$open" ]]; then
  open="$(sort -V <<<"$open" | tail -n 1)"
  if [[ "$(printf '%s\n%s\n' "$branch" "${open%% *}" | sort -V | tail -n 1)" != "${open%% *}" ]]; then
    fail "open the release $tag: ${open##* } is open for a lower version" \
      "Close it, then run pr-merge again."
  fi
  echo "opened: ${open##* }"
  exit 0
fi

head="$(gh api "repos/$repo/git/ref/heads/$default" --jq .object.sha 2>"$errs")" ||
  fail "read $default"
log="repos/$repo/contents/CHANGELOG.md?ref=$head"
b64="$(gh api "$log" --jq .content 2>"$errs")" || fail "read CHANGELOG.md"
blob="$(gh api "$log" --jq .sha 2>"$errs")" || fail "read CHANGELOG.md"
old="$(base64 -d <<<"$b64" 2>"$errs")" || fail "decode CHANGELOG.md"
if grep -qF "## [$version]" <<<"$old"; then
  fail "open the release $version: CHANGELOG.md already has its heading" \
    "Find the merged pull request that added this heading, and run pr-merge" \
    "again on it: that run makes the tag at the right commit."
fi
new="$(awk -v v="$version" -v day="$(date -u +%F)" '
  { print }
  !done && /^## \[Unreleased\]/ { print "\n## [" v "] - " day; done = 1 }
' <<<"$old")"
if [[ "$new" == "$old" ]]; then
  fail "open the release $version: CHANGELOG.md has no ## [Unreleased] heading" \
    "Add that heading above the notes, then run pr-merge again."
fi
# The compare links at the end, when the file has them.
new="$(awk -v v="$version" -v tag="$tag" '
  /^\[Unreleased\]: .*\/compare\/.*\.\.\.HEAD$/ {
    base = $0; sub(/^\[Unreleased\]: /, "", base); sub(/\.\.\.HEAD$/, "", base)
    from = base; sub(/.*\/compare\//, "", from)
    sub(/\/compare\/.*/, "/compare/", base)
    print "[Unreleased]: " base tag "...HEAD"
    print "[" v "]: " base from "..." tag
    next
  }
  { print }
' <<<"$new")"

printf '%s\n' "$new" >"$errs.new" || fail "write the new CHANGELOG.md"

# An existing branch starts again at the default branch only when it is left
# from a closed release PR. A branch with no PR can hold the work of a person.
if ! gh api -X POST "repos/$repo/git/refs" -f "ref=refs/heads/$branch" \
  -f "sha=$head" >/dev/null 2>"$errs"; then
  grep -q 'already exists' "$errs" || fail "create the branch $branch"
  prs="$(gh api "repos/$repo/pulls?state=all&head=${repo%%/*}:$branch" \
    --jq '.[] | "\(.state) \(.base.ref) \(.html_url)"' 2>"$errs")" ||
    fail "read the pull requests of $branch"
  # Another run opened it since the list above.
  mine="$(sed -n "s#^open $default ##p" <<<"$prs" | head -n 1)"
  if [[ -n "$mine" ]]; then
    echo "opened: $mine"
    exit 0
  fi
  other="$(sed -n 's/^open [^ ]* //p' <<<"$prs" | head -n 1)"
  if [[ -n "$other" ]]; then
    fail "use the branch $branch: $other is open from it into another branch" \
      "Merge or close that pull request, then run pr-merge again."
  fi
  if [[ -z "$prs" ]]; then
    fail "use the branch $branch: it exists and has no pull request" \
      "Another run can be opening it, so run pr-merge again first. Delete the" \
      "branch only when it still has no pull request."
  fi
  was="$(gh api "repos/$repo/git/ref/heads/$branch" --jq .object.sha 2>"$errs")" ||
    fail "read the branch $branch"
  echo "note: $branch is left from a closed release pull request, and starts" \
    "again. It was at $was." >&2
  gh api -X PATCH "repos/$repo/git/refs/heads/$branch" -f "sha=$head" \
    -F force=true >/dev/null 2>"$errs" || fail "reset the old branch $branch"
fi
# A failure leaves no branch behind.
undo() {
  local first
  first="$(cat "$errs")"
  if ! gh api -X DELETE "repos/$repo/git/refs/heads/$branch" >/dev/null 2>"$errs"; then
    printf '%s; delete %s: %s' "$first" "$branch" "$(cat "$errs")" >"$errs.all"
    mv "$errs.all" "$errs"
    fail "$1" "Delete the branch $branch, then run pr-merge again."
  fi
  printf '%s' "$first" >"$errs"
  fail "$1"
}
{ jq -n --arg m "chore: release $tag" --arg b "$branch" --arg s "$blob" \
  --rawfile c "$errs.new" \
  '{message: $m, branch: $b, sha: $s, content: ($c | @base64)}' |
  gh api -X PUT "repos/$repo/contents/CHANGELOG.md" --input - >/dev/null; } 2>"$errs" ||
  undo "write CHANGELOG.md"

body="## Why

$repo#$number merged a change with release notes, and no release has it yet.

## What

Adds the heading \`## [$version]\` to CHANGELOG.md. The merge makes the tag \`$tag\`, and the tag starts the release workflow, which publishes. A published version stays public.

## Test

The version is the next one by semver for the notes under \`## [Unreleased]\`. It is above every \`v\` tag and every version heading, and not below the version in Cargo.toml. No code changes.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
pr="$({ jq -n --arg t "chore: release $tag" --arg b "$body" --arg h "$branch" --arg d "$default" \
  '{title: $t, body: $b, head: $h, base: $d}' |
  gh api -X POST "repos/$repo/pulls" --input - --jq .html_url; } 2>"$errs")" ||
  undo "open the release pull request"
echo "opened: $pr"
