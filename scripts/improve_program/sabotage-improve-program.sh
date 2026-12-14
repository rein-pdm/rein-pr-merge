#!/bin/sh
# Replace the rein.json check in a copy of scripts/improve_program/improve-program.sh
# with a check that always passes, then check that the test fails. A test that
# still passes does not guard the gate.
cd "$(dirname "$0")/../.." || exit 1
root=$(pwd)
script=scripts/improve_program/improve-program.sh
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's#gh api "repos/\$repo/contents/rein.json"#true#' \
  "$root/$script" > "$tmp/$script"
if cmp -s "$root/$script" "$tmp/$script"; then
  echo "sabotage did not apply: the rein.json gate text is not in $script"
  exit 1
fi
if (cd "$tmp" && bash scripts/improve_program/test-improve-program.sh) |
  grep -q '^FAIL a repo without rein.json is not started'; then
  echo "sabotage fails as expected: the test catches the removed rein.json gate"
  exit 0
fi
echo "sabotage passed: the test does not guard the rein.json gate"
exit 1
