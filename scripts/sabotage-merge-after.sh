#!/bin/sh
# Flip the merge_after guard in a copy of merge_commit/merge/merge_checked.rein, then check that
# the walk fails. A walk that still passes does not guard the merge.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if (merge_after) {/if (!merge_after) {/' \
  "$root/merge_commit/merge/merge_checked.rein" > "$tmp/merge_commit/merge/merge_checked.rein"
if cmp -s "$root/merge_commit/merge/merge_checked.rein" "$tmp/merge_commit/merge/merge_checked.rein"; then
  echo "sabotage did not apply: the guard text is not in merge_commit/merge/merge_checked.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a ready PR with a merge order never reaches the merge'; then
  echo "sabotage fails as expected: the merge_after walk catches the flip"
  exit 0
fi
echo "sabotage passed: the walks do not guard the merge_after branch"
exit 1
