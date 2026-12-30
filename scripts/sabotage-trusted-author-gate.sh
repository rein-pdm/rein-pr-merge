#!/bin/sh
# Flip the trusted_author guard in a copy of author_gate.rein, then check that the
# walk fails. A walk that still passes does not guard the trusted branch.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if (trusted_author) {/if (!trusted_author) {/' \
  "$root/author_gate.rein" > "$tmp/author_gate.rein"
if cmp -s "$root/author_gate.rein" "$tmp/author_gate.rein"; then
  echo "sabotage did not apply: the guard text is not in author_gate.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a PR by another author never reaches the merge unless asked or trusted'; then
  echo "sabotage fails as expected: the trusted author walk catches the flip"
  exit 0
fi
echo "sabotage passed: the walks do not guard the trusted_author branch"
exit 1
