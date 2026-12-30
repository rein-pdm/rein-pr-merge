#!/bin/sh
# Check that sync-base.sh asks needs-sync.sh first, skips the update when the
# branch is current, maps each answer of pr-handling's update-branch.sh to the
# right result, falls back to the update with no pr-sync, and fails loudly with
# no pr-handling.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/pr-handling/scripts" "$tmp/pr-sync/scripts"
UB_LOG="$tmp/ub-log"
export UB_LOG
cat >"$tmp/pr-handling/scripts/update-branch.sh" <<'STUB'
#!/bin/sh
echo ran >>"$UB_LOG"
[ "$UB_EXIT" = 0 ] || { echo "boom"; exit "$UB_EXIT"; }
echo "$UB_WORD"
STUB
cat >"$tmp/pr-sync/scripts/needs-sync.sh" <<'STUB'
#!/bin/sh
[ "${NS_EXIT:-0}" = 0 ] || { echo "boom" >&2; exit "$NS_EXIT"; }
echo "${NS_WORD:-sync}"
STUB
chmod +x "$tmp/pr-sync/scripts/needs-sync.sh"
URL=https://github.com/fideslayer/registry/pull/9
check() { # <name> <word> <exit> <want result>
  out=$(REIN_PR_SYNC_DIR="$tmp/pr-sync" REIN_PR_HANDLING_DIR="$tmp/pr-handling" UB_WORD=$2 UB_EXIT=$3 bash scripts/sync-base.sh "$URL")
  case $out in
    *"\"result\":\"$4\""*) echo "ok   $1" ;;
    *) echo "FAIL $1: want $4 in: $out"; fail=1 ;;
  esac
}
check "up to date passes" up_to_date 0 up_to_date
check "an updated branch needs new checks" updated 0 updated
check "a fork or promotion head is skipped" skipped 0 skipped
check "a conflict blocks" conflict 0 blocked
check "an error word blocks" error 0 blocked
check "a failed script blocks" x 4 blocked
check "an unknown word blocks" weird 0 blocked
rm -f "$UB_LOG"
out=$(REIN_PR_SYNC_DIR="$tmp/pr-sync" REIN_PR_HANDLING_DIR="$tmp/pr-handling" NS_WORD=current UB_WORD=updated UB_EXIT=0 bash scripts/sync-base.sh "$URL")
if [ -e "$UB_LOG" ]; then
  echo "FAIL a current branch skips the update: update-branch.sh ran"; fail=1
elif [ "$out" != '{"result":"up_to_date","reason":"-"}' ]; then
  echo "FAIL a current branch skips the update: got $out"; fail=1
else
  echo "ok   a current branch skips the update"
fi
rm -f "$UB_LOG"
out=$(REIN_PR_SYNC_DIR="$tmp/pr-sync" REIN_PR_HANDLING_DIR="$tmp/pr-handling" NS_EXIT=1 UB_WORD=updated UB_EXIT=0 bash scripts/sync-base.sh "$URL")
if [ -e "$UB_LOG" ]; then
  echo "FAIL a failed needs-sync blocks without update: update-branch.sh ran"; fail=1
else
  case $out in
    *'"result":"blocked"'*) echo "ok   a failed needs-sync blocks without update" ;;
    *) echo "FAIL a failed needs-sync blocks without update: got $out"; fail=1 ;;
  esac
fi
rm -f "$UB_LOG"
out=$(REIN_PR_SYNC_DIR="$tmp/no-pr-sync" REIN_PR_HANDLING_DIR="$tmp/pr-handling" UB_WORD=updated UB_EXIT=0 bash scripts/sync-base.sh "$URL" 2>/dev/null)
if [ ! -e "$UB_LOG" ]; then
  echo "FAIL a missing pr-sync falls back to the update: update-branch.sh did not run"; fail=1
elif [ "$out" != '{"result":"updated","reason":"-"}' ]; then
  echo "FAIL a missing pr-sync falls back to the update: got $out"; fail=1
else
  echo "ok   a missing pr-sync falls back to the update"
fi
if REIN_PR_HANDLING_DIR="$tmp/missing" bash scripts/sync-base.sh "$URL" >/dev/null 2>&1; then
  echo "FAIL a missing pr-handling must fail"; fail=1
else
  echo "ok   a missing pr-handling fails"
fi
exit $fail
