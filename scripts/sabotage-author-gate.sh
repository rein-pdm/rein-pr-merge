#!/bin/sh
# Flip a guard in a copy of author_gate.rein, then check that its walk fails. A
# walk that still passes does not guard the branch. Two copies: the own_pr guard,
# and the dependabot_only guard, each with its own walk run.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)

# flip <file> <sed script> <walk name that must fail> <what the guard is>
flip() {
  tmp=$(mktemp -d) || exit 1
  cp -R "$root/." "$tmp/" || { rm -rf "$tmp"; exit 1; }
  sed "$2" "$root/$1" > "$tmp/$1"
  if cmp -s "$root/$1" "$tmp/$1"; then
    echo "sabotage did not apply: the guard text is not in $1"
    rm -rf "$tmp"; exit 1
  fi
  if (cd "$tmp" && sh scripts/test-flow-rules.sh) | grep -q "^FAIL $3"; then
    echo "sabotage fails as expected: the walk catches the flip of $4"
    rm -rf "$tmp"; return 0
  fi
  echo "sabotage passed: the walks do not guard the $4 branch"
  rm -rf "$tmp"; return 1
}

status=0
flip author_gate.rein 's/if (own_pr) {/if (!own_pr) {/' \
  'a PR by another author never reaches the merge unless asked or trusted' \
  own_pr || status=1
flip author_gate/dependabot_gate.rein 's/if (dependabot_only.failure === "none") {/if (true) {/' \
  'a PR by another author that is not Dependabot-only never reaches the merge' \
  dependabot_only || status=1
exit "$status"
