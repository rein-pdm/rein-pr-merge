#!/usr/bin/env bash
# Check has-cargo.sh: a crate at the merge commit, none (404), a read error, a
# PR with no merge commit, a bad link and no argument. A stub gh on PATH answers
# from FAKE_* variables, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  *"/pulls/"*"merge_commit_sha"*)
    [ "$FAKE_PR" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_SHA" ;;
  *"/contents/Cargo.toml?ref="*)
    case "$FAKE_CARGO" in
      yes) echo "Cargo.toml"; exit 0 ;;
      missing) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      *) echo "gh: HTTP 500" >&2; exit 1 ;;
    esac ;;
  *) echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# check <name> <want stdout> <want exit> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3
  shift 3
  out=$(env PATH="$tmp/bin:$PATH" FAKE_SHA=0123456789abcdef FAKE_CARGO=yes \
    FAKE_PR=ok "$@" bash scripts/has-cargo.sh rein-lang/rein#1 2>/dev/null)
  code=$?
  if [ "$out" = "$want" ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: printed '$out' exit $code, want '$want' exit $want_code"
    fail=1
  fi
}

check "a crate at the merge commit prints true" true 0
check "no Cargo.toml (404) prints false" false 0 FAKE_CARGO=missing
check "a read error of Cargo.toml exits 1" "" 1 FAKE_CARGO=error
check "a failed PR read exits 1" "" 1 FAKE_PR=error
check "no merge commit exits 1" "" 1 FAKE_SHA=null
check "no merge commit sha exits 1" "" 1 FAKE_SHA=
out=$(env PATH="$tmp/bin:$PATH" bash scripts/has-cargo.sh not-a-link 2>&1)
code=$?
if [ "$code" = 2 ] && [ "$out" = "usage: has-cargo.sh <pr-url | owner/repo#N>" ]; then
  echo "ok   a bad link prints usage and exits 2"
else
  echo "FAIL a bad link: printed '$out' exit $code"
  fail=1
fi
exit $fail
