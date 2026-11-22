#!/usr/bin/env bash
# Merge a PR only at the commit that passed its checks.
# Usage: merge-gated.sh <pr-url> <sha> [--squash|--merge|--rebase]
# <sha> is the head commit that passed: the CI checks, or, in a repo with no
# CI, the local checks of claim/sync/merge/check_locally. The merge is pinned
# to it, so GitHub refuses the merge if the head moved. A CI repo must also
# have all its checks passing (gh pr checks). The branch is kept: after the
# merge, scripts/delete-merged-branch.sh points child PRs at the default branch
# and deletes it.
# Prints merged on success. Any refusal or error prints refused and exits 1.
set -euo pipefail

trap 'echo "refused: error at line $LINENO"; exit 1' ERR

usage="usage: merge-gated.sh <pr-url> <sha> [--squash|--merge|--rebase]"
if [[ ! "${1:-}" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+/?$ ]]; then
  echo "$usage" >&2
  false
fi
if [[ ! "${2:-}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "$usage" >&2
  false
fi
url="$1"
sha="$2"
method="${3:---squash}"
case "$method" in
  --squash | --merge | --rebase) ;;
  *)
    echo "$usage" >&2
    false
    ;;
esac
dir="$(cd "$(dirname "$0")" && pwd)"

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

gh pr merge "$url" "$method" --match-head-commit "$sha"
echo merged
