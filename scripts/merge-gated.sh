#!/usr/bin/env bash
# Merge a PR only at the commit that passed its checks.
# Usage: merge-gated.sh <pr-url | owner/repo#N> <sha> [--squash|--merge|--rebase]
# <sha> is the head commit that passed its CI checks. The merge is pinned
# to it, so GitHub refuses the merge if the head moved. A CI repo must also
# have all its checks passing (gh pr checks). The branch is kept: after the
# merge, scripts/delete-merged-branch.sh points child PRs at the default branch
# and deletes it.
# A squash merge takes its subject and body from scripts/squash-message.sh. A
# squash or --merge commit ends with the merger identity (scripts/merger-identity.sh).
# Prints merged on success. Any refusal or error prints refused and exits 1.
# A merge whose outcome cannot be read prints unknown and exits 1.
# A usage error prints nothing on stdout and exits 2.
# A PR merges only into the default branch: a base that is not the default
# branch is refused, and scripts/retarget-pr.sh moves the PR first. The one
# exception is a promotion: a release/promote-* head of this repo into main or
# master. A merge
# refused as not mergeable syncs the branch with its base; the head moved, so
# the refusal says the checks run again on the new head.
set -euo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
trap 'echo "refused: error at line $LINENO"; exit 1' ERR

usage="usage: merge-gated.sh <pr-url | owner/repo#N> <sha> [--squash|--merge|--rebase]"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "$usage" >&2
  exit 2
fi
[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"
if [[ ! "${2:-}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "$usage" >&2
  exit 2
fi
sha="$2"
method="${3:---squash}"
case "$method" in
  --squash | --merge | --rebase) ;;
  *)
    echo "$usage" >&2
    exit 2
    ;;
esac

# True when the PR is merged at the pinned head. A retried merge may have
# merged before its answer failed, so this is asked before a refusal.
# Returns 2 when the PR cannot be read: the merge may have landed.
merged_at_pin() {
  local view state head
  view="$(gh pr view "$number" --repo "$repo" --json state,mergeCommit,headRefOid \
    --jq '.state + " " + .headRefOid')" || return 2
  read -r state head <<<"$view"
  [[ "$state" == MERGED && "$head" == "$sha" ]]
}

# A merge refused as not mergeable: sync the branch with its base, then read
# the head again. A sync moves the head, so the checks must run on the new one.
sync_after_refusal() {
  local now number state
  state="$(gh pr view "$url" --json mergeStateStatus --jq .mergeStateStatus)"
  if [[ "$state" != BEHIND ]]; then
    echo "refused: not mergeable ($state), not behind its base: nothing synced"
    exit 1
  fi
  number="${url##*/}"
  if ! gh api -X PUT "repos/$repo/pulls/$number/update-branch" \
    -f expected_head_sha="$sha" >/dev/null 2>&1; then
    echo "refused: not mergeable, and the sync with the base failed"
    exit 1
  fi
  now="$(gh pr view "$url" --json headRefOid --jq .headRefOid)"
  if [[ "$now" == "$sha" ]]; then
    echo "refused: not mergeable at $sha, and the sync left the head as it was"
    exit 1
  fi
  echo "refused: synced with the base; the head is now $now, $sha was checked: run the checks on $now"
  exit 1
}

# Errors worth another try: a 401 or 5xx, and the GraphQL glitches GitHub
# reports on a merge (a query timeout, a base that moved under the merge).
transient='HTTP (401|5[0-9]{2})|GraphQL: Something went wrong|GraphQL: Base branch was modified'
# One merge call. A transient error gets up to 3 tries, 2 then 4 seconds apart.
# The head pin (--match-head-commit) stays on every try, so the gate holds.
# Any other failure stops at once: it is GitHub's answer, not a glitch.
merge_pr() {
  local out try retried=0
  for try in 1 2 3; do
    if out="$(gh pr merge "$@" 2>&1)"; then
      return 0
    fi
    if [[ $try -eq 3 ]] || ! grep -Eq "$transient" <<<"$out"; then
      break
    fi
    retried=1
    sleep $((2 * try))
  done
  # After a retry, the last answer can be a refusal (405 "already merged")
  # although an earlier attempt merged the PR.
  if [[ $retried -eq 1 ]]; then
    local pin=0
    merged_at_pin || pin=$?
    [[ $pin -ne 0 ]] || return 0
    if [[ $pin -eq 2 ]]; then
      echo "unknown: merge may have landed, check PR"
      exit 1
    fi
  fi
  echo "$out" >&2
  if grep -q 'not mergeable' <<<"$out"; then
    sync_after_refusal
  fi
  return 1
}

head="$(gh pr view "$number" --repo "$repo" --json headRefOid --jq .headRefOid)"
if [[ "$head" != "$sha" ]]; then
  echo "refused: the head moved to $head; $sha was checked"
  exit 1
fi

# Only the default branch takes a merge. A stacked part on another base stops
# here: scripts/retarget-pr.sh points it at the default branch first. The one
# exception is a production promotion: a release/promote-* branch of this repo
# (not a fork) into main or master.
# Lower case without ${x,,}: macOS ships bash 3.2, which lacks it.
lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }
repo="$(sed -E 's#^https://github\.com/([^/]+/[^/]+)/pull/.*#\1#' <<<"$url")"
base="$(gh pr view "$url" --json baseRefName --jq .baseRefName)"
default="$(gh repo view "$repo" --json defaultBranchRef --jq .defaultBranchRef.name)"
if [[ "$base" != "$default" ]]; then
  read -r head_ref head_owner head_name <<<"$(gh pr view "$url" \
    --json headRefName,headRepository,headRepositoryOwner \
    --jq '[.headRefName, (.headRepositoryOwner.login // ""), (.headRepository.name // "")] | join(" ")')"
  if [[ "$head_ref" =~ ^release/promote- && ("$base" == main || "$base" == master) ]] &&
    [[ "$(lower "$head_owner")/$(lower "$head_name")" == "$(lower "$repo")" ]]; then
    echo "promotion: merging $head_ref into $base" >&2
  else
    echo "refused: base $base is not the default branch $default; retarget the PR to $default first (scripts/retarget-pr.sh)"
    exit 1
  fi
fi

# validation_marked: the only red check is FidesLayer validation, and the owner-rule
# marker that pr-handling's validation-only-red.sh posts is newer than the head commit.
# pr-merge honours that decision; it does not judge the review again.
validation_marked() {
  local checks red me head_at marker number="${url##*/}"
  checks="$(gh pr checks "$url" --json name,bucket 2>/dev/null || true)"
  red="$(jq -r '[.[] | select(.bucket == "fail" or .bucket == "pending" or .bucket == "cancel")
    | .name] | join(" ")' <<<"${checks:-[]}")" || return 1
  [[ "$red" == validation ]] || return 1
  me="$(gh api user --jq .login)" || return 1
  head_at="$(gh api "repos/$repo/commits/$sha" --jq .commit.committer.date)" || return 1
  marker="$(gh api --paginate "repos/$repo/issues/$number/comments" --jq ".[]
    | select(.user.login == \"$me\" and (.body | startswith(\"🤖 FidesLayer validation red; owner rule\")))
    | .created_at" | sort | tail -n 1)" || return 1
  [[ -n "$marker" && "$marker" > "$head_at" ]]
}

# A has-ci failure stops here (ERR trap), so it never skips the CI checks.
has="$("$dir/has-ci.sh" "$url")"
if [[ "$has" == true ]] && ! gh pr checks "$url" >/dev/null 2>&1; then
  if ! validation_marked; then
    echo "refused: a check on $sha is red or pending, and it is not the FidesLayer validation check under the owner rule"
    exit 1
  fi
fi

# FidesLayer: the agent's merge hook cannot see the gh pr merge below.
if ! why="$("$dir/fideslayer-gate.sh" "$repo" "$number" "$sha")"; then
  echo "refused: $why"
  exit 1
fi

body="$(mktemp)"
msg="$(mktemp)"
trap 'rm -f "$body" "$msg"' EXIT
if [[ "$method" == --squash ]]; then
  # The squash message is built here, without a Claude Haiku co-author trailer.
  # The merger identity trailers end it. They join a trailer block directly; after
  # a plain body they need a blank line, or git would not parse them as trailers.
  "$dir/squash-message.sh" "$url" >"$msg"
  subject="$(head -n 1 "$msg")"
  tail -n +2 "$msg" >"$body"
  ident="$("$dir/merger-identity.sh")"
  # git parses only a last paragraph that is all trailers, so test the parse.
  parsed="$({ cat "$body"; echo "$ident"; } | git interpret-trailers --parse)"
  grep -q '^Merged-By-Host: ' <<<"$parsed" || echo >>"$body"
  echo "$ident" >>"$body"
  merge_pr "$url" --squash --subject "$subject" --body-file "$body" \
    --match-head-commit "$sha"
elif [[ "$method" == --merge ]]; then
  # A merge commit has no squash message: its body holds the identity only.
  title="$(gh pr view "$url" --json title --jq .title)" || {
    echo "unknown: cannot read the PR title"
    exit 1
  }
  "$dir/merger-identity.sh" >"$body"
  merge_pr "$url" --merge --subject "$title (#$number)" --body-file "$body" \
    --match-head-commit "$sha"
else
  # A rebase keeps the commits, so it cannot carry an identity.
  merge_pr "$url" "$method" --match-head-commit "$sha"
fi
echo merged
