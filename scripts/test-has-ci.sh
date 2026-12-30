#!/bin/sh
# Check that has-ci.sh hands the question to pr-handling's has-ci.sh: the
# answer, the arguments and the exit code pass through, and a missing
# pr-handling fails loudly. pr-handling's own script is tested in its repo.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/pr-handling/scripts"
cat >"$tmp/pr-handling/scripts/has-ci.sh" <<'STUB'
#!/bin/sh
echo "called: $*"
[ -n "$HAS_CI_ANSWER" ] || exit 7
echo "$HAS_CI_ANSWER"
STUB
URL=https://github.com/fideslayer/registry/pull/9

out=$(REIN_PR_HANDLING_DIR="$tmp/pr-handling" HAS_CI_ANSWER=true bash scripts/has-ci.sh "$URL")
if [ "$out" != "$(printf 'called: %s\ntrue' "$URL")" ]; then
  echo "FAIL the answer and the URL pass through: $out"
  fail=1
fi

out=$(REIN_PR_HANDLING_DIR="$tmp/pr-handling" HAS_CI_ANSWER=false bash scripts/has-ci.sh "$URL")
case $out in
  *"false"*) ;;
  *) echo "FAIL a false answer passes through: $out"; fail=1 ;;
esac

out=$(REIN_PR_HANDLING_DIR="$tmp/pr-handling" HAS_CI_ANSWER=true bash scripts/has-ci.sh fideslayer/registry#9)
if [ "$out" != "$(printf 'called: %s\ntrue' "$URL")" ]; then
  echo "FAIL the owner/repo#N form reaches pr-handling as a URL: $out"
  fail=1
fi

out=$(REIN_PR_HANDLING_DIR="$tmp/pr-handling" HAS_CI_ANSWER=true bash scripts/has-ci.sh ../registry#9 2>/dev/null); rc=$?
if [ "$rc" != 2 ] || [ -n "$out" ]; then
  echo "FAIL a bad form exits 2 with no stdout: rc=$rc out=$out"
  fail=1
fi

rc=0
REIN_PR_HANDLING_DIR="$tmp/pr-handling" bash scripts/has-ci.sh "$URL" >/dev/null 2>&1 || rc=$?
if [ "$rc" != 7 ]; then
  echo "FAIL the exit code of pr-handling passes through: want 7, got $rc"
  fail=1
fi

out=$(REIN_PR_HANDLING_DIR="$tmp/missing" bash scripts/has-ci.sh "$URL" 2>&1)
rc=$?
case $out in
  *"pr-handling is not installed"*) ;;
  *) echo "FAIL a missing pr-handling is not named: $out"; fail=1 ;;
esac
if [ "$rc" = 0 ]; then
  echo "FAIL a missing pr-handling exits 0"
  fail=1
fi

if [ "$fail" = 0 ]; then echo "ok: has-ci tests passed"; fi
exit "$fail"
