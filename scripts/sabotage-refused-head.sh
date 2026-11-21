#!/bin/sh
# Drop the check that a refused head is never run again, in a copy of
# merge_once.rein, then check that a walk fails. A walk that still passes
# does not guard the refused-head rule across runs.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit/merge/merge_checked/merge_once.rein
sed 's/  if (refused_before) {/  if (false) {/' \
  "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the refused-before check is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a refused head is never run again'; then
  echo "sabotage fails as expected: the walk catches the dropped check"
  exit 0
fi
echo "sabotage passed: the walks do not guard the refused-head check"
exit 1
