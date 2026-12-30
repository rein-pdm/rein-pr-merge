#!/bin/sh
# Checks that the steps that decide "is a review point open" take the answer
# from pr-handling's scripts/open-points.sh, fail closed when it is missing or
# fails, and do not copy the rule. The walks are in test-flow-rules.sh.
cd "$(dirname "$0")/.." || exit 1
fail=0
GI=track_points/project/github_issue.rein
NT=track_points/project/no_tracker.rein
OR=track_points/owner_read.rein
# has NAME FILE TEXT: FILE holds the fixed text TEXT.
has() {
  if grep -qF -- "$3" "$2"; then echo "ok   $1"; else echo "FAIL $1: no '$3' in $2"; fail=1; fi
}
# lacks NAME FILE TEXT: FILE does not hold the fixed text TEXT.
lacks() {
  if grep -qF -- "$3" "$2"; then echo "FAIL $1: '$3' in $2"; fail=1; else echo "ok   $1"; fi
}
# first_before NAME FILE FIRST LATER: the first FIRST line comes before the first LATER line.
first_before() {
  a=$(grep -nF -- "$3" "$2" | head -n 1 | cut -d: -f1)
  b=$(grep -nF -- "$4" "$2" | head -n 1 | cut -d: -f1)
  if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: '$3' must come before '$4' in $2"; fail=1
  fi
}
for f in "$GI" "$NT"; do
  has "$f reads the open decision from open-points.sh" "$f" 'bash "$H/scripts/open-points.sh"'
  has "$f finds the installed pr-handling copy" "$f" 'node_modules/pr-handling)"'
  has "$f fails closed when the script is missing or fails" "$f" 'read is no when the script is'
  has "$f takes open only from a true print" "$f" 'open is yes only when it prints true'
  lacks "$f keeps no copy of the rule" "$f" 'is closed when'
  lacks "$f keeps no copy of the open rule" "$f" 'A point is open when'
done
first_before "$GI skips before any none-open branch" "$GI" '!check.read' 'noteNoPoints(pr=pr)'
first_before "$NT skips before any merge" "$NT" '!check.read' 'mergeCommit(pr=pr)'
lacks "$NT has no prose none-open field" "$NT" 'none_open'
# The owner read asks about Critical points only: it takes the rule for a review
# body from the same script.
has "$OR reads the review body rule from open-points.sh" "$OR" 'bash "$H/scripts/open-points.sh"'
has "$OR finds the installed pr-handling copy" "$OR" 'node_modules/pr-handling)"'
has "$OR fails closed when the script is missing or fails" "$OR" 'when the script is missing or exits nonzero'
lacks "$OR keeps no copy of the label forms" "$OR" 'issue (Critical):'
lacks "$OR keeps no copy of the empty form" "$OR" 'Critical: none'
lacks "$OR keeps no copy of the dismissed rule" "$OR" 'DISMISSED'
exit $fail
