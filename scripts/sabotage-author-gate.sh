#!/bin/sh
# Flip the own_pr guard in a copy of merge_commit.rein, then check that the
# walk fails. A walk that still passes does not guard the author gate.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
sed 's/if (own_pr) {/if (!own_pr) {/' \
  "$root/merge_commit.rein" > "$tmp/merge_commit.rein"
if cmp -s "$root/merge_commit.rein" "$tmp/merge_commit.rein"; then
  echo "sabotage did not apply: the guard text is not in merge_commit.rein"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a PR by another author never reaches the merge unless asked'; then
  echo "sabotage fails as expected: the author gate walk catches the flip"
  exit 0
fi
echo "sabotage passed: the walks do not guard the own_pr branch"
exit 1
