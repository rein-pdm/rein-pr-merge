#!/bin/sh
# Remove each stacked clause from a copy of main/prepare.rein, one at a time, then
# check that its walk fails. A walk that still passes does not guard the clause.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
fail=0
# sabotage <sed script> <walk name>: remove one clause in a copy, run the walks.
sabotage() {
  tmp=$(mktemp -d) || exit 1
  cp -R "$root/." "$tmp/" || exit 1
  sed "$1" "$root/main/prepare.rein" > "$tmp/main/prepare.rein"
  if cmp -s "$root/main/prepare.rein" "$tmp/main/prepare.rein"; then
    echo "sabotage did not apply: the $2 text is not in main/prepare.rein"
    fail=1
  elif (cd "$tmp" && sh scripts/test-flow-rules.sh) |
    grep -Eq "^FAIL $2(:|\$)"; then
    echo "sabotage fails as expected: the walk catches the removal of $2"
  else
    echo "sabotage passed: the walks do not guard the $2"
    fail=1
  fi
  rm -rf "$tmp"
}
sabotage 's/is the head branch of another pull request that is/is some branch/' \
  "the stacked request names the open-PR criterion"
sabotage 's/, or that is MERGED and whose head branch is not the default branch//' \
  "the stacked request names the merged-parent criterion"
sabotage 's#A long-lived head never counts: the default branch, develop, or release/\*\.##' \
  "a long-lived parent branch is not a stack parent"
exit $fail
