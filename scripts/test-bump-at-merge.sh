#!/bin/sh
# Check the rule of bump-at-merge.sh offline: none when the head is greater,
# else bump with the base patch plus one; a version that is not X.Y.Z exits 2.
cd "$(dirname "$0")/.." || exit 1
fail=0
check() { # <name> <want> <args...>
  name=$1 want=$2
  shift 2
  got=$(bash scripts/bump-at-merge.sh --rule "$@" 2>/dev/null)
  if [ "$got" = "$want" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want $want, got $got"
    fail=1
  fi
}
check "a greater head is not bumped" none 0.70.50 0.70.49
check "an equal head is bumped" "bump 0.70.49" 0.70.48 0.70.48
check "a lower head is bumped" "bump 0.70.49" 0.70.10 0.70.48
check "base 0.70.9 bumps to 0.70.10" "bump 0.70.10" 0.70.9 0.70.9
check "a head of 0.70.10 beats base 0.70.9" none 0.70.10 0.70.9
check_usage() { # <name> <args...>
  name=$1
  shift
  bash scripts/bump-at-merge.sh --rule "$@" >/dev/null 2>&1
  rc=$?
  if [ "$rc" = 2 ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: exit $rc, want 2"
    fail=1
  fi
}
check_usage "a non-version head exits 2" x 0.70.1
check_usage "a two-part base exits 2" 0.70.1 0.70
check_usage "a version with a v prefix exits 2" v0.70.1 0.70.1
# The guard that keeps the bump to its version line (the function as written in the script).
eval "$(sed -n '/^changed_lines()/p' scripts/bump-at-merge.sh)"
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
printf '{\n  "name": "x",\n  "version": "0.70.1"\n}\n' >"$tmp/a.json"
printf '{\n  "name": "x",\n  "version": "0.70.2"\n}\n' >"$tmp/b.json"
printf '{\n  "name": "y",\n  "version": "0.70.2"\n}\n' >"$tmp/c.json"
got=$(changed_lines "$tmp/a.json" "$tmp/b.json")
if [ "$got" = 2 ]; then echo "ok   a version-only change is two diff lines"
else echo "FAIL a version-only change: want 2, got $got"; fail=1; fi
got=$(changed_lines "$tmp/a.json" "$tmp/c.json")
if [ "$got" -ne 2 ]; then echo "ok   a change to another line is not version-only"
else echo "FAIL another line change looked version-only"; fail=1; fi
exit $fail
