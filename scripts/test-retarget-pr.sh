#!/bin/sh
# Offline checks of scripts/retarget-pr.sh: the REST PATCH call, the base it
# reads back, and the refusals. A stub gh on PATH answers from RET_BASE.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/scripts"
cp scripts/retarget-pr.sh scripts/pr-url.sh "$tmp/scripts/"
chmod +x "$tmp/scripts"/*.sh
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "api -X PATCH repos/o/r/pulls/7 -f base="*)
    echo "$*" >>"$FAKE_DIR/patches"
    [ -z "$PATCH_FAIL" ] || { echo "HTTP 422" >&2; exit 1; }
    echo "${RET_BASE:-main}" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

run() { # run [VAR=value ...] <args...>: one call, its output in out and status in rc
  rm -f "$tmp/patches"
  out=$(env PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" "$@" 2>&1)
  rc=$?
}
check() { # check NAME WANT_RC WANT_TEXT: WANT_TEXT starts the last output line
  last=$(printf '%s\n' "$out" | tail -n 1)
  case $last in
    "$3"*) ;;
    *) echo "FAIL $1: want '$3' as the last line, got: $out"; fail=1; return ;;
  esac
  if [ "$rc" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: exit $rc, want $2"; fail=1; fi
}

run bash "$tmp/scripts/retarget-pr.sh" https://github.com/o/r/pull/7 main
check "a PR URL is retargeted with the REST PATCH" 0 "retargeted: https://github.com/o/r/pull/7 base=main"
if grep -q -- "-f base=main" "$tmp/patches" 2>/dev/null; then
  echo "ok   the PATCH sends base=main"
else
  echo "FAIL the PATCH does not send base=main"; fail=1
fi
run bash "$tmp/scripts/retarget-pr.sh" o/r#7 main
check "owner/repo#N is the same PR" 0 "retargeted: https://github.com/o/r/pull/7 base=main"
run RET_BASE=develop bash "$tmp/scripts/retarget-pr.sh" https://github.com/o/r/pull/7 main
check "a base that reads back different is refused" 1 "refused: https://github.com/o/r/pull/7 has base develop"
run PATCH_FAIL=1 bash "$tmp/scripts/retarget-pr.sh" https://github.com/o/r/pull/7 main
check "a failed PATCH is refused" 1 "refused: the retarget of https://github.com/o/r/pull/7 to main failed"
run bash "$tmp/scripts/retarget-pr.sh" https://github.com/o/r/pull/7 -x
check "a base that starts with a dash is refused as usage" 2 "usage:"
run bash "$tmp/scripts/retarget-pr.sh" https://github.com/o/r/pull/7 a..b
check "a base with .. is refused as usage" 2 "usage:"
run bash "$tmp/scripts/retarget-pr.sh" not-a-pr main
check "a bad PR is refused as usage" 2 "usage:"
exit $fail
