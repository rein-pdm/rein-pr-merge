#!/bin/sh
# Offline checks of scripts/install-pending.sh. A copy of the script runs beside
# a stub release-rein-program.sh, which prints FAKE_RELEASE_OUT and exits with
# FAKE_RELEASE_CODE, and logs its PR and RELEASE_INSTALL_NOW.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/state"
cp scripts/install-pending.sh "$tmp/bin/install-pending.sh"
cat >"$tmp/bin/release-rein-program.sh" <<'STUB'
#!/bin/sh
echo "release $1 install_now=$RELEASE_INSTALL_NOW" >>"$LOG"
printf '%b\n' "$FAKE_RELEASE_OUT"
exit "${FAKE_RELEASE_CODE:-0}"
STUB
chmod +x "$tmp/bin/install-pending.sh" "$tmp/bin/release-rein-program.sh"
PR=https://github.com/o/r/pull/7

# run <name> <want text> <want exit> [VAR=value ...]: the script runs with the
# state dir in $tmp/state; the output must hold the want text.
run() {
  name=$1 want=$2 want_code=$3
  shift 3
  : >"$tmp/log"
  out=$(env PATH="$PATH" LOG="$tmp/log" PR_MERGE_STATE="$tmp/state" "$@" \
    bash "$tmp/bin/install-pending.sh" 2>&1)
  code=$?
  case $out in
    *"$want"*) hit=yes ;;
    *) hit=no ;;
  esac
  if [ "$hit" = yes ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got exit $code: $out"
    fail=1
  fi
}

# record <name> <expected file state: present | absent>
record() {
  if [ -e "$tmp/state/pending-install" ]; then got=present; else got=absent; fi
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: record $got"; fail=1; fi
}

rm -f "$tmp/state/pending-install"
run "nothing pending prints nothing pending" 'nothing pending' 0
record "nothing pending writes no record" absent

printf '%s\n' "$PR" >"$tmp/state/pending-install"
run "a released install prints the release line" 'released: v0.15.0' 0 \
  FAKE_RELEASE_OUT='installed: v0.15.0\nreleased: v0.15.0'
record "a released install removes the record" absent
if grep -q "^release $PR install_now=1$" "$tmp/log"; then
  echo "ok   the install runs the release script for the PR with RELEASE_INSTALL_NOW=1"
else
  echo "FAIL the install call: $(cat "$tmp/log")"; fail=1
fi

printf '%s\n' "$PR" >"$tmp/state/pending-install"
run "a failed install keeps the record" 'failed: installed none not 0.15.0' 1 \
  FAKE_RELEASE_OUT='failed: installed none not 0.15.0' FAKE_RELEASE_CODE=1
record "a failed install keeps the record" present

run "a skipped last line keeps the record" 'skipped: tag v0.15.0 exists' 0 \
  FAKE_RELEASE_OUT='skipped: tag v0.15.0 exists'
record "a skipped last line keeps the record" present

rm -f "$tmp/state/pending-install"
if [ "$fail" = 0 ]; then
  echo "all install-pending checks passed"
else
  echo "install-pending checks failed"
fi
exit "$fail"
