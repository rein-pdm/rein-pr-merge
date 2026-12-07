#!/usr/bin/env bash
# Print one JSON line saying whether pr-merge should start production-promotion
# for the merged pull request <pr-url>. promote is true only when the PR is
# merged into develop, the owner has an infrastructure repo whose develop
# digests file pins this repo as a deployed service, and the merge commit is known.
# A gh error prints promote false with reason "unreadable: <error>" and exits 0,
# so the caller never fails. A field with no value prints "-".
# Usage: promotion-target.sh <pr-url | owner/repo#N>
dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: promotion-target.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/[0-9]+$ ]]
owner="${BASH_REMATCH[1]}"
repo="${BASH_REMATCH[2]}"
infra="$owner/infrastructure"
# shortcut: the digests path is copied from production-promotion's config.sh; read it from one place if a second copy appears.
digests_path="infra/environments/production/cloud-run/image-digests.auto.tfvars.json"
err="$(mktemp)"
trap 'rm -f "$err"' EXIT
commit="-"

# emit <promote> <commit> <reason>: the one JSON line.
emit() {
  jq -cn --argjson promote "$1" --arg service "$repo" --arg commit "$2" \
    --arg infra_repo "$infra" --arg reason "$3" \
    '{promote: $promote, service: $service, commit: $commit, infra_repo: $infra_repo, reason: $reason}'
}
# unreadable: a gh or jq error, shortened to one line. Ends the run.
unreadable() {
  emit false "$commit" "unreadable: $(tr '\n' ' ' <"$err" | head -c 200)"
  exit 0
}

if ! line="$(gh pr view "$ref" --json state,baseRefName,mergeCommit \
  --jq '[.state, .baseRefName, (.mergeCommit.oid // "-")] | @tsv' 2>"$err")"; then
  unreadable
fi
IFS=$'\t' read -r state base sha <<<"$line"
if [[ "$state" != MERGED ]]; then
  emit false "-" "not merged: the pull request is $state"
  exit 0
fi
if [[ "$base" != develop ]]; then
  emit false "$sha" "base is not develop: $base"
  exit 0
fi
if [[ ! "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  emit false "-" "no merge commit"
  exit 0
fi
commit="$sha"

if ! digests="$(gh api "repos/$infra/contents/$digests_path?ref=develop" \
  -H 'Accept: application/vnd.github.raw' 2>"$err")"; then
  if grep -q 'HTTP 404' "$err"; then
    emit false "$commit" "no infra repo: $infra has no digests file on develop"
    exit 0
  fi
  unreadable
fi
if ! pinned="$(jq -r --arg s "/$repo@" \
  '[(.image_digests // {}) | to_entries[] | select(.value | contains($s))] | length' \
  <<<"$digests" 2>"$err")"; then
  unreadable
fi
if [[ "$pinned" == 0 ]]; then
  emit false "$commit" "not a deployed service: no image_digests entry for $repo"
  exit 0
fi
emit true "$commit" "merged to develop; $repo is a deployed service"
