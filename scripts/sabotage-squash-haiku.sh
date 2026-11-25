#!/bin/sh
# Make the Haiku filter match nothing, in a copy of squash-message.sh, then
# check that the tests fail. A test run that still passes does not guard the
# Haiku trailer removal.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=scripts/squash-message.sh
sed 's/claude haiku/claude haiku-never/' "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the Haiku filter is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-squash-message.sh) | grep -q '^FAIL'; then
  echo "sabotage fails as expected: the tests catch the dropped filter"
  exit 0
fi
echo "sabotage passed: the tests do not guard the Haiku filter"
exit 1
