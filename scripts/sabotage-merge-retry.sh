#!/bin/sh
# Drop the rule that stops the merge delegate at a refusal, in a copy of
# merge_once.rein, then check that a walk fails. A walk that still passes
# does not guard the no-retry rule.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit/merge/merge_checked/merge_once.rein
sed 's/stop at once: do not run/stop at once: run/' \
  "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the stop rule is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL the merge delegate forbids a retry after a refusal'; then
  echo "sabotage fails as expected: the walk catches the dropped stop rule"
  exit 0
fi
echo "sabotage passed: the walks do not guard the no-retry rule"
exit 1
