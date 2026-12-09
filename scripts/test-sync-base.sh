#!/bin/sh
# Check that sync-base.sh maps each answer of pr-handling's update-branch.sh
# to the right result, and fails loudly with no pr-handling.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/pr-handling/scripts"
cat >"$tmp/pr-handling/scripts/update-branch.sh" <<'STUB'
#!/bin/sh
[ "$UB_EXIT" = 0 ] || { echo "boom"; exit "$UB_EXIT"; }
echo "$UB_WORD"
STUB
URL=https://github.com/fideslayer/registry/pull/9
check() { # <name> <word> <exit> <want result>
  out=$(REIN_PR_HANDLING_DIR="$tmp/pr-handling" UB_WORD=$2 UB_EXIT=$3 bash scripts/sync-base.sh "$URL")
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
if REIN_PR_HANDLING_DIR="$tmp/missing" bash scripts/sync-base.sh "$URL" >/dev/null 2>&1; then
  echo "FAIL a missing pr-handling must fail"; fail=1
else
  echo "ok   a missing pr-handling fails"
fi
exit $fail
