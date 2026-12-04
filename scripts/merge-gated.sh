#!/usr/bin/env bash
# Merge a PR only at the commit that passed its checks.
# Usage: merge-gated.sh <pr-url | owner/repo#N> <sha> [--squash|--merge|--rebase]
# <sha> is the head commit that passed: the CI checks, or, in a repo with no
# CI, the local checks of claim/sync/merge/check_locally. The merge is pinned
# to it, so GitHub refuses the merge if the head moved. A CI repo must also
# have all its checks passing (gh pr checks). The branch is kept: after the
# merge, scripts/delete-merged-branch.sh points child PRs at the default branch
# and deletes it.
# A squash merge takes its subject and body from scripts/squash-message.sh.
# Prints merged on success. Any refusal or error prints refused and exits 1.
# A merge whose outcome cannot be read prints unknown and exits 1.
# A usage error prints nothing on stdout and exits 2.
set -euo pipefail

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

# One merge call. A transient 401 or 5xx gets one more try after 2 seconds.
# Any other failure stops at once: it is GitHub's answer, not a glitch.
merge_pr() {
  local out try retried=0
  for try in 1 2; do
    if out="$(gh pr merge "$@" 2>&1)"; then
      return 0
    fi
    if [[ $try -eq 2 ]] || ! grep -Eq 'HTTP (401|5[0-9]{2})' <<<"$out"; then
      break
    fi
    retried=1
    sleep 2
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
  return 1
}

head="$(gh pr view "$number" --repo "$repo" --json headRefOid --jq .headRefOid)"
if [[ "$head" != "$sha" ]]; then
  echo "refused: the head moved to $head; $sha was checked"
  exit 1
fi

# A has-ci failure stops here (ERR trap), so it never skips the CI checks.
has="$("$dir/has-ci.sh" "$url")"
if [[ "$has" == true ]]; then
  gh pr checks "$url" >/dev/null
fi

if [[ "$method" == --squash ]]; then
  # The squash message is built here, without a Claude Haiku co-author trailer.
  # --merge and --rebase keep the commits, so they cannot clean trailers.
  body="$(mktemp)"
  trap 'rm -f "$body" "${msg:-}"' EXIT
  msg="$(mktemp)"
  "$dir/squash-message.sh" "$url" >"$msg"
  subject="$(head -n 1 "$msg")"
  tail -n +2 "$msg" >"$body"
  merge_pr "$url" --squash --subject "$subject" --body-file "$body" \
    --match-head-commit "$sha"
else
  merge_pr "$url" "$method" --match-head-commit "$sha"
fi
echo merged
