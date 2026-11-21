#!/bin/sh
# Drop the owner question of a refused merge in a copy of not_merged.rein,
# then check that a walk fails. A walk that still passes does not guard the
# owner question for a refused merge.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/." "$tmp/" || exit 1
target=merge_commit/merge/merge_checked/merge_once/not_merged.rein
sed 's/return askUser(question=question.line);/return `Return: skipped ${pr}.`;/' \
  "$root/$target" > "$tmp/$target" || exit 1
if cmp -s "$root/$target" "$tmp/$target"; then
  echo "sabotage did not apply: the askUser call is not in $target"
  exit 1
fi
if (cd "$tmp" && sh scripts/test-flow-rules.sh) |
  grep -q '^FAIL a refused merge asks the owner for the merge order'; then
  echo "sabotage fails as expected: the walk catches the dropped question"
  exit 0
fi
echo "sabotage passed: the walks do not guard the owner question"
exit 1
