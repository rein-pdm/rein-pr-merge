#!/usr/bin/env bash
# Wait for the checks of a version bump commit, so the same run can merge it.
# Usage: wait-bump.sh <pr-url | owner/repo#N> <accepted-sha> <bump-sha>
# Prints one JSON line {"result": "merge" | "end", "reason", "repo", "branch"}.
# merge only when the bump commit changes only the version, each check name of
# the accepted head passed or was skipped on the bump commit, the head and the
# base did not move, no one else claimed the PR, and no review or comment came
# since the bump. Every other case, and any read error, prints end.
# Waits at most WAIT_BUMP_MAX seconds (1800), one read each WAIT_BUMP_POLL (60).
# Exits 2 on bad usage.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if [[ $# -ne 3 || ! "$2" =~ ^[0-9a-f]{40}$ || ! "$3" =~ ^[0-9a-f]{40}$ ]] ||
  ! url="$(bash "$dir/pr-url.sh" "$1")"; then
  echo "usage: wait-bump.sh <pr-url | owner/repo#N> <accepted-sha> <bump-sha>" >&2
  exit 2
fi
old="$2" new="$3"
[[ "$url" =~ ^https://github\.com/([^/]+/[^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}" number="${BASH_REMATCH[2]}"
branch=""
say() {
  jq -cn --arg r "$1" --arg w "$2" --arg repo "$repo" --arg b "$branch" \
    '{result: $r, reason: $w, repo: $repo, branch: $b}'
  exit 0
}
trap 'say end "a read failed at line $LINENO"' ERR

claim="$(readlink -f "${REIN_PR_CLAIM_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-claim}" 2>/dev/null || true)/scripts/claim.sh"
# Keep this run's claim alive over the wait; end when another session has one.
hold_claim() {
  local s
  s="$(bash "$claim" status "$url")" || say end "cannot read the claim"
  case "$s" in
    mine) bash "$claim" renew "$url" "the checks of the bump commit" >/dev/null || say end "the claim renew failed" ;;
    none) ;;
    *) say end "another session claimed the PR" ;;
  esac
}

# One commit on the accepted head that changes only the version line of
# package.json and, in the README, only install pin versions.
version_only() {
  gh api "repos/$repo/compare/$old...$new" | jq -e --arg old "$old" '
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
      else false end))' >/dev/null
}

version_only || say end "the new head changes more than the version"

# The check names of the accepted head. The new head must report each of them,
# so a check that did not register yet never reads as passed.
want="$({
  gh api --paginate "repos/$repo/commits/$old/check-runs?per_page=100" --jq '.check_runs[].name'
  gh api "repos/$repo/commits/$old/status?per_page=100" --jq '.statuses[].context'
} | jq -Rsc 'split("\n") | map(select(. != "")) | unique')"
[[ "$want" != "[]" ]] || say end "the accepted head has no checks to compare"

deadline=$((SECONDS + ${WAIT_BUMP_MAX:-1800}))
while :; do
  hold_claim
  view="$(gh pr view "$url" --json state,isDraft,headRefOid,baseRefName)"
  [[ "$(jq -r '"\(.state) \(.isDraft) \(.headRefOid)"' <<<"$view")" == "OPEN false $new" ]] ||
    say end "the head moved or the PR is not open and ready"
  # gh pr checks exits nonzero while checks are red or pending.
  checks="$(gh pr checks "$url" --json name,bucket 2>/dev/null)" || true
  state="$(jq -r --argjson want "$want" '
    if any(.[]; .bucket == "fail" or .bucket == "cancel") then "red"
    elif ($want - [.[].name]) == [] and all(.[]; .bucket == "pass" or .bucket == "skipping") then "green"
    else "pending" end' <<<"${checks:-[]}")"
  case "$state" in
    green) break ;;
    red) say end "a check failed on the new head" ;;
  esac
  ((SECONDS < deadline)) || say end "the checks did not finish in time"
  sleep "${WAIT_BUMP_POLL:-60}"
done

# Read again after the wait: what the merge relies on must still hold.
branch="$(jq -r .baseRefName <<<"$view")"
behind="$(gh api "repos/$repo/compare/$branch...$new" --jq .behind_by)"
[[ "$behind" == 0 ]] || say end "the base moved"
since="$(gh api "repos/$repo/commits/$new" --jq .commit.committer.date)"
fresh="$({
  gh api --paginate "repos/$repo/pulls/$number/reviews" --jq ".[] | select(.submitted_at >= \"$since\") | .id"
  gh api --paginate "repos/$repo/pulls/$number/comments" --jq ".[] | select(.created_at >= \"$since\") | .id"
  gh api --paginate "repos/$repo/issues/$number/comments" --jq ".[] | select(.created_at >= \"$since\"
    and .user.type != \"Bot\" and (.body | test(\"^🤖 (Claimed|Released) by\") | not)) | .id"
})"
[[ -z "$fresh" ]] || say end "a review or comment came after the bump"
head="$(gh pr view "$url" --json headRefOid --jq .headRefOid)"
[[ "$head" == "$new" ]] || say end "the head moved"
say merge "-"
