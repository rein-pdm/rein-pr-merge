#!/bin/sh
# Drop the stop after a refusal note that cannot be posted, in a copy of
# not_merged.rein, then check that a walk fails. A walk that still passes
# does not guard the stop that keeps a later run from a silent retry.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit/merge/merge_checked/merge_once/not_merged.rein
sed 's/  if (!released) {/  if (false) {/' \
  "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the note check is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a refusal whose note is not posted stops, does not ask'; then
  echo "sabotage fails as expected: the walk catches the dropped note stop"
  exit 0
fi
echo "sabotage passed: the walks do not guard the note stop"
exit 1
