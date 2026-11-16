#!/bin/sh
# Remove the open-PR criterion from a copy of main.rein, then check that the
# walk fails. A walk that still passes does not guard the criterion.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/is the head branch of another pull request that is/is some branch/' \
  "$root/main.rein" > "$tmp/main.rein"
if cmp -s "$root/main.rein" "$tmp/main.rein"; then
  echo "sabotage did not apply: the criterion text is not in main.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL the stacked request names the open-PR criterion'; then
  echo "sabotage fails as expected: the criterion walk catches the removal"
  exit 0
fi
echo "sabotage passed: the walk does not guard the open-PR criterion"
exit 1
