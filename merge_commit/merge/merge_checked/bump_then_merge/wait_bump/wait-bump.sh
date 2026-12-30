#!/usr/bin/env bash
# Wait for the checks of a version bump commit, so the same run can merge it.
# Usage: wait-bump.sh <pr-url | owner/repo#N> <accepted-sha> <bump-sha>
# Prints one JSON line {"failure", "detail", "repo", "branch"}. failure is one
# word of wait_bump/failure.struct.rein; none means merge. claimed and
# claim_unknown: another session holds or may hold the claim, so release nothing.
# none only when the bump commit changes only the version, each check name of
# the accepted head passed or was skipped on the bump commit, the head and the
# base did not move, no one else claimed the PR, and no review or comment came
# since the bump. Every other case, and any read error, names a failure. Its
# detail names the cause and the run code. Progress goes to stderr.
# Waits at most WAIT_BUMP_MAX seconds (1800), one read each WAIT_BUMP_POLL (60).
# Exits 2 on bad usage.
set -euo pipefail

run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
dir="$(cd "$(dirname "$0")" && pwd)"
if [[ $# -ne 3 || ! "$2" =~ ^[0-9a-f]{40}$ || ! "$3" =~ ^[0-9a-f]{40}$ ]] ||
  ! url="$(bash "$dir/../../../../../scripts/pr-url.sh" "$1")"; then
  echo "usage: wait-bump.sh <pr-url | owner/repo#N> <accepted-sha> <bump-sha>. Run code: $run_code" >&2
  exit 2
fi
old="$2" new="$3"
[[ "$url" =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}" number="${BASH_REMATCH[2]}"
branch="-" # rein refuses an empty answer field
say() {
  local why="$2"
  [[ "$1" == none ]] || why="$why. Run code: $run_code"
  jq -cn --arg f "$1" --arg w "$why" --arg repo "$repo" --arg b "$branch" \
    '{failure: $f, detail: $w, repo: $repo, branch: $b}'
  exit 0
}
tmp="$(mktemp -d)" || say script_failed "cannot make a temp folder"
trap 'cat "$tmp/log" >&3 2>/dev/null; rm -rf "$tmp"' EXIT
# Stderr is kept, so the ERR trap can name the error. EXIT prints it.
exec 3>&2 2>"$tmp/log"
failed() {
  say script_failed "wait-bump.sh failed at line $1: $(head -n1 "$tmp/log")"
}
trap 'failed $LINENO' ERR
cause() { head -n1 "$tmp/err"; }
# try WHAT CMD...: the output of CMD in $out; a failed CMD ends the run.
try() {
  local what="$1"
  shift
  out="$("$@" 2>"$tmp/err")" || say read_failed "cannot $what: $(cause)"
}

claim="$(readlink -f "${REIN_PR_CLAIM_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-claim}" 2>/dev/null || true)/scripts/claim.sh"
# The claim status in $out. An unread claim may be another session's, so it is
# never released.
read_claim() {
  out="$(bash "$claim" status "$url" 2>"$tmp/err")" || say claim_unknown "cannot read the claim: $(cause)"
}
# Keep this run's claim alive over the wait; end when another session has one.
hold_claim() {
  read_claim
  case "$out" in
    mine)
      bash "$claim" renew "$url" "the checks of the bump commit" >/dev/null 2>"$tmp/renew" && return 0
      # The refusal may mean that another session holds the pull request now.
      read_claim
      case "$out" in
        mine | none) say renew_failed "cannot renew the claim: $(head -n1 "$tmp/renew")" ;;
      esac
      say claimed "another session claimed the PR" ;;
    none) ;;
    *) say claimed "another session claimed the PR" ;;
  esac
}

# One commit on the accepted head that changes only the version line of
# package.json and, in the README, only install pin versions.
version_only() {
  jq -e --arg old "$old" '
    def lines($c): [(.patch // "") | split("\n")[] | select(startswith($c)) | .[1:]];
    def one($re): lines("-") as $a | lines("+") as $b
      | ($a | length) > 0
        and ([$a[] | gsub($re; "V")] == [$b[] | gsub($re; "V")]);
    .status == "ahead" and .total_commits == 1
    and ([.commits[0].parents[].sha] == [$old])
    and any(.files[]; .filename == "package.json")
    and all(.files[]; .status == "modified" and (
      if .filename == "package.json" then
        (lines("-") | length) == 1
        and (lines("-")[0] | test("^\\s*\"version\"\\s*:\\s*\"[0-9]+\\.[0-9]+\\.[0-9]+\",?$"))
        and one("[0-9]+\\.[0-9]+\\.[0-9]+")
      elif (.filename | test("^readme(\\.[a-z]+)?$"; "i")) then
        one("#v[0-9]+\\.[0-9]+\\.[0-9]+")
      else false end))' <<<"$1" >/dev/null
}

try "read the bump commit" gh api "repos/$repo/compare/$old...$new"
# jq -e exits 1 for a false answer and higher for an error.
rc=0
version_only "$out" 2>"$tmp/err" || rc=$?
case $rc in
  0) ;;
  1) say not_version_only "the new head changes more than the version" ;;
  *) say diff_unreadable "cannot check the diff: $(cause)" ;;
esac

# The check names of the accepted head. The new head must report each of them,
# so a check that did not register yet never reads as passed.
try "read the check runs of the accepted head" \
  gh api --paginate "repos/$repo/commits/$old/check-runs?per_page=100" --jq '.check_runs[].name'
runs="$out"
try "read the statuses of the accepted head" \
  gh api "repos/$repo/commits/$old/status?per_page=100" --jq '.statuses[].context'
want="$(printf '%s\n%s\n' "$runs" "$out" | jq -Rsc 'split("\n") | map(select(. != "")) | unique')"
[[ "$want" != "[]" ]] || say no_checks "the accepted head has no checks to compare"

deadline=$((SECONDS + ${WAIT_BUMP_MAX:-1800}))
while :; do
  hold_claim
  try "read the pull request" gh pr view "$url" --json state,isDraft,headRefOid,baseRefName
  view="$out"
  seen="$(jq -r '"\(.state) \(.isDraft) \(.headRefOid)"' <<<"$view")"
  if [[ "$seen" != "OPEN false $new" ]]; then
    read -r pr_state draft head <<<"$seen"
    say pr_changed "the head moved or the PR is not open and ready: read state $pr_state, draft $draft, head $head; want head $new"
  fi
  # gh pr checks exits nonzero while checks are red or pending, and prints no
  # JSON while the new head has no check yet.
  if ! checks="$(gh pr checks "$url" --json name,bucket 2>"$tmp/err")" && [[ -z "$checks" ]]; then
    grep -q 'no checks reported' "$tmp/err" || say checks_unreadable "cannot read the checks: $(cause)"
    checks='[]'
  fi
  if ! jq -es 'length == 1 and (.[0] | type) == "array"' <<<"$checks" >/dev/null 2>&1; then
    why="$(cause)"
    [[ -n "$why" ]] || why="$(head -n1 <<<"$checks")"
    say checks_unreadable "cannot read the checks: ${why:-gh printed nothing}"
  fi
  state="$(jq -r --argjson want "$want" '
    [.[] | select(.bucket == "fail" or .bucket == "cancel") | .name] as $red
    | (($want - [.[].name]) + [.[] | select(.bucket != "pass" and .bucket != "skipping") | .name]) as $wait
    | if $red != [] then "red \($red | join(", "))"
      elif $wait == [] then "green"
      else "pending \($wait | join(", "))" end' <<<"$checks")"
  case "$state" in
    green) break ;;
    red\ *) say check_failed "a check failed on the new head: ${state#red }" ;;
  esac
  ((SECONDS < deadline)) || say checks_timeout "the checks did not finish in time: ${state#pending }"
  echo "wait-bump.sh: waiting for: ${state#pending }" >&3
  sleep "${WAIT_BUMP_POLL:-60}"
done

# Read again after the wait: what the merge relies on must still hold.
branch="$(jq -r .baseRefName <<<"$view")"
try "compare the head with the base" gh api "repos/$repo/compare/$branch...$new" --jq .behind_by
[[ "$out" == 0 ]] || say base_moved "the base moved"
try "read the date of the bump commit" gh api "repos/$repo/commits/$new" --jq .commit.committer.date
since="$out"
try "read the reviews" \
  gh api --paginate "repos/$repo/pulls/$number/reviews" --jq ".[] | select(.submitted_at >= \"$since\") | .id"
fresh="$out"
try "read the review comments" \
  gh api --paginate "repos/$repo/pulls/$number/comments" --jq ".[] | select(.created_at >= \"$since\") | .id"
fresh+="$out"
try "read the comments" \
  gh api --paginate "repos/$repo/issues/$number/comments" --jq ".[] | select(.created_at >= \"$since\"
    and .user.type != \"Bot\" and (.body | test(\"^🤖 (Claimed|Released) by\") | not)) | .id"
fresh+="$out"
[[ -z "$fresh" ]] || say new_comment "a review or comment came after the bump"
try "read the head again" gh pr view "$url" --json headRefOid,reviewDecision --jq '"\(.headRefOid) \(.reviewDecision)"'
[[ "${out%% *}" == "$new" ]] || say pr_changed "the head moved to ${out%% *}; want $new"
# Covers a change request posted before the bump commit, which the date filter above misses.
[[ "${out#* }" != CHANGES_REQUESTED ]] || say changes_requested "a review requests changes"
say none "-"
