#!/bin/sh
# Invert the freeze check in a copy of merge_commit.rein, so a frozen branch
# goes on to the merge and a free one is held, then check that a walk fails.
# A walk that still passes does not guard the hold.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit.rein
sed 's/if (freeze.frozen) {/if (!freeze.frozen) {/' \
  "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the freeze check is not in $target"
  exit 1
fi
if ! (cd "$tmp" && rein check . > /dev/null 2>&1); then
  echo "sabotage is not valid rein: rein check fails on the copy"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a freeze in force holds the merge'; then
  echo "sabotage fails as expected: the walk catches the freeze hold"
  exit 0
fi
echo "sabotage passed: the walks do not guard the freeze hold"
exit 1
