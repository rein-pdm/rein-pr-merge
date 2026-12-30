#!/bin/sh
# Remove the updated-branch stop in a copy of merge_checked.rein, then check
# that a walk fails. A walk that still passes does not guard the base sync.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit/merge/merge_checked.rein
sed 's/if (sync.result === "updated") {/if (sync.result === "never") {/' \
  "$root/$target" > "$tmp/$target"
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the guard text is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL an updated branch waits for new checks'; then
  echo "sabotage fails as expected: the sync walk catches the removed stop"
  exit 0
fi
echo "sabotage passed: the walks do not guard the base sync"
exit 1
