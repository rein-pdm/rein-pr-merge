#!/bin/sh
# Flip the owner_must_know branch in a copy of merge_commit/draft_or_merge.rein, then check
# that the walk fails. A walk that still passes does not guard the branch.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if (owner_must_know) {/if (!owner_must_know) {/' \
  "$root/merge_commit/draft_or_merge.rein" > "$tmp/merge_commit/draft_or_merge.rein"
if cmp -s "$root/merge_commit/draft_or_merge.rein" "$tmp/merge_commit/draft_or_merge.rein"; then
  echo "sabotage did not apply: the branch text is not in merge_commit/draft_or_merge.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a draft with an owner-level item'; then
  echo "sabotage fails as expected: the owner-level walk catches the flip"
  exit 0
fi
echo "sabotage passed: the walks do not guard the owner-level branch"
exit 1
