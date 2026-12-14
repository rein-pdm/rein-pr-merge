#!/bin/sh
# Drop the topic gate in a copy of scripts/improve-program.sh, then check that
# the test fails. A test that still passes does not guard the topic.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if \[\[ "\$topic" != true \]\]; then/if false; then/' \
  "$root/scripts/improve-program.sh" > "$tmp/scripts/improve-program.sh"
if cmp -s "$root/scripts/improve-program.sh" "$tmp/scripts/improve-program.sh"; then
  echo "sabotage did not apply: the topic gate text is not in scripts/improve-program.sh"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-improve-program.sh) |
  grep -q '^FAIL a repo without the topic is not started'; then
  echo "sabotage fails as expected: the topic test catches the removed gate"
  exit 0
fi
echo "sabotage passed: the test does not guard the topic gate"
exit 1
