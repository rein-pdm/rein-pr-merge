#!/usr/bin/env bash
# Offline checks of scripts/verify-release.sh. Stub gh and curl on PATH answer
# from FAKE_* variables, so no network call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
[ "$FAKE_BODY" = "-" ] && exit 1
printf '%s' "$FAKE_BODY"
STUB
cat >"$tmp/bin/curl" <<'STUB'
#!/bin/sh
case "$*" in *"/crates/$FAKE_BAD/"*) exit 22 ;; esac
case "$*" in *"-A verify-release"*) echo "<p>readme</p>" ;; *) exit 2 ;; esac
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"

# check <name> <want line> <exit code> [VAR=value ...]; crates are a and b.
check() {
  name=$1 want=$2 want_code=$3
  shift 3
  out=$(env PATH="$tmp/bin:$PATH" VERIFY_TIMEOUT=0 VERIFY_INTERVAL=0 \
    FAKE_BODY="notes" FAKE_BAD=none "$@" \
    bash scripts/verify-release.sh o/r v1.2.3 a b 2>&1)
  code=$?
  if [ "$out" = "$want" ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got exit $code: $out"
    fail=1
  fi
}

check "a release with a body and readmes is verified" verified 0
check "an empty release body is a gap" \
  "gap: no GitHub release body for v1.2.3" 0 FAKE_BODY=
check "a missing release is a gap" \
  "gap: no GitHub release body for v1.2.3" 0 FAKE_BODY=-
check "a missing crates.io readme is a gap" \
  "gap: no crates.io readme for b 1.2.3" 0 FAKE_BAD=b
check "every gap is named, and the exit stays 0" \
  "gap: no GitHub release body for v1.2.3; no crates.io readme for a 1.2.3" 0 \
  FAKE_BODY= FAKE_BAD=a
out=$(bash scripts/verify-release.sh o/r v1.2.3 2>&1); code=$?
if [ "$code" = 2 ] && [[ $out == usage:* ]]; then echo "ok   no crate is a usage error"
else echo "FAIL no crate: exit $code: $out"; fail=1; fi
exit $fail
