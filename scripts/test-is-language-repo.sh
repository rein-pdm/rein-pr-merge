#!/usr/bin/env bash
# Check is-language-repo.sh: the language repo, its case, another repo of the
# same owner, a bad link, and no argument.
cd "$(dirname "$0")/.." || exit 1
fail=0
check() {
  got=$(bash scripts/is-language-repo.sh "$1" 2>/dev/null)
  if [[ "$got" != "$2" ]]; then
    echo "FAIL: $1 printed '$got', want '$2'" >&2
    fail=1
  fi
}
check https://github.com/rein-lang/rein/pull/282 true
check https://github.com/Rein-Lang/REIN/pull/1 true
check https://github.com/rein-lang/examples/pull/5 false
check https://github.com/rein-lang/rein-lang.com/pull/131 false
check https://github.com/tupe12334/rein/pull/2 false
check rein-lang/rein#282 true
check rein-lang/examples#5 false
check not-a-link ""
check "rein-lang/rein#" ""
check "" ""
exit $fail
