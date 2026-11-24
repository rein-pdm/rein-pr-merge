#!/bin/sh
# Flip the personal_repo guard in a copy of main.rein, then check that the
# walk fails. A walk that still passes does not guard the personal branch.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if (personal_repo) {/if (!personal_repo) {/' \
  "$root/main.rein" > "$tmp/main.rein"
if cmp -s "$root/main.rein" "$tmp/main.rein"; then
  echo "sabotage did not apply: the guard text is not in main.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a PR by another author never reaches the merge unless asked or personal'; then
  echo "sabotage fails as expected: the personal repo walk catches the flip"
  exit 0
fi
echo "sabotage passed: the walks do not guard the personal_repo branch"
exit 1
