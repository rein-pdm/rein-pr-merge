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
# A usage error prints nothing on stdout and exits 2.
set -euo pipefail

trap 'echo "refused: error at line $LINENO"; exit 1' ERR

usage="usage: merge-gated.sh <pr-url | owner/repo#N> <sha> [--squash|--merge|--rebase]"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "$usage" >&2
  exit 2
fi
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

head="$(gh pr view "$url" --json headRefOid --jq .headRefOid)"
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
  gh pr merge "$url" --squash --subject "$subject" --body-file "$body" \
    --match-head-commit "$sha"
else
  gh pr merge "$url" "$method" --match-head-commit "$sha"
fi
echo merged
