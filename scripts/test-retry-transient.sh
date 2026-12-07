#!/bin/sh
# Check retry-transient.sh: a command runs once, and runs again only when it
# fails with "cannot read program". Stubs count their runs in a counter file.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/stub.sh" <<'STUB'
#!/bin/sh
# usage: stub.sh <counter-file> <mode>
echo x >>"$1"
runs=$(wc -l <"$1" | tr -d ' ')
case $2 in
  pass) echo ok ;;
  once) if [ "$runs" -eq 1 ]; then echo "cannot read program code-freeze" >&2; exit 1; fi; echo ok ;;
  always) echo "cannot read program code-freeze"; exit 1 ;;
  other) echo "boom"; exit 3 ;;
esac
STUB
chmod +x "$tmp/stub.sh"

# check <name> <mode> <want exit> <want runs>
check() {
  name=$1 mode=$2 want_code=$3 want_runs=$4
  counter="$tmp/count.$mode"
  rm -f "$counter"
  sh scripts/retry-transient.sh "$tmp/stub.sh" "$counter" "$mode" >/dev/null 2>&1
  code=$?
  runs=$(wc -l <"$counter" 2>/dev/null | tr -d ' ')
  if [ "$code" = "$want_code" ] && [ "$runs" = "$want_runs" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want exit $want_code runs $want_runs, got exit $code runs $runs"
    fail=1
  fi
}

check "a passing command runs once" pass 0 1
check "a transient failure then a pass is retried and exits 0" once 0 2
check "a transient failure twice exits nonzero after two runs" always 1 2
check "another failure runs once and keeps its status" other 3 1

if [ "$fail" = 0 ]; then echo "ok: retry-transient tests passed"; fi
exit $fail
