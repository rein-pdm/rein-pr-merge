#!/bin/sh
# Flip a guard in a copy of author_gate.rein, then check that its walk fails. A
# walk that still passes does not guard the branch. Two copies: the own_pr guard,
# and the dependabot_only guard, each with its own walk run.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)

# flip <sed script> <walk name that must fail> <what the guard is>
flip() {
  tmp=$(mktemp -d) || exit 1
  cp -R "$root/." "$tmp/" || { rm -rf "$tmp"; exit 1; }
  sed "$1" "$root/author_gate.rein" > "$tmp/author_gate.rein"
  if cmp -s "$root/author_gate.rein" "$tmp/author_gate.rein"; then
    echo "sabotage did not apply: the guard text is not in author_gate.rein"
    rm -rf "$tmp"; exit 1
  fi
  if (cd "$tmp" && sh scripts/test-flow-rules.sh) | grep -q "^FAIL $2"; then
    echo "sabotage fails as expected: the walk catches the flip of $3"
    rm -rf "$tmp"; return 0
  fi
  echo "sabotage passed: the walks do not guard the $3 branch"
  rm -rf "$tmp"; return 1
}

status=0
flip 's/if (own_pr) {/if (!own_pr) {/' \
  'a PR by another author never reaches the merge unless asked or trusted' \
  own_pr || status=1
flip 's/if (dependabot_only) {/if (!dependabot_only) {/' \
  'a PR by another author that is not Dependabot-only never reaches the merge' \
  dependabot_only || status=1
exit "$status"
