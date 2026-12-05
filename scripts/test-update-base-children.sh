#!/bin/sh
# Offline checks of scripts/update-base-children.sh. A stub gh on PATH answers
# from FAKE_* variables and logs each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  *"state=open"*)
    [ "$FAKE_LIST_FAIL" = true ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s\n' "$FAKE_ROWS" ;;
  "api user --jq .login") echo me ;;
  *"pull/9 --json author"*) echo stranger ;;
  *"--json author"*) echo me ;;
  "search prs"*) echo 0 ;;
  *"people.json"*) echo "gh: HTTP 404" >&2; exit 1 ;;
  *" --jq .merged") echo "$FAKE_MERGED" ;;
  *" --jq .base.ref") echo main ;;
  *"pulls/5 --jq .mergeable"|*"pulls/10 --jq .mergeable") echo true ;;
  *"pulls/6 --jq .mergeable") echo false ;;
  *"pulls/8 --jq .mergeable") echo null ;;
  *"pulls/10/update-branch") echo "gh: HTTP 422" >&2; exit 1 ;;
  *"update-branch") exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# 5 clean, 6 conflicts, 8 mergeable never known, 9 other author,
# 10 refused by GitHub, 11 on another base.
ROWS="$(printf '5\tmain\n6\tmain\n8\tmain\n9\tmain\n10\tmain\n11\tdev\n')"

# run <url> [VAR=value ...]: run the worker in the foreground.
run() {
  url=$1; shift
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_ROWS="$ROWS" FAKE_LIST_FAIL=false UPDATE_BASE_CHILDREN_WORKER=1 \
    UPDATE_BASE_CHILDREN_WAIT=0 "$@" \
    bash scripts/update-base-children.sh "$url" "${SKIP-}" 2>&1)
  code=$?
}
# has <name> <text>: the last output holds the text.
has() {
  case $out in
    *"$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: want '$2', got: $out"; fail=1 ;;
  esac
}
# no_call <name> <text>: no gh call of the last run holds the text.
no_call() {
  if grep -q -- "$2" "$tmp/log"; then echo "FAIL $1"; fail=1
  else echo "ok   $1"; fi
}

PR=https://github.com/o/r/pull/7
run ""
has "no URL prints usage" 'usage: update-base-children.sh'
run "$PR" FAKE_MERGED=false
has "a PR that is not merged is skipped" 'skipped: not merged'
no_call "a PR that is not merged updates no branch" update-branch
run "$PR"
has "a clean child is updated" 'updated: #5'
has "a child with conflicts is a conflict" 'conflict: #6'
has "a child whose mergeable stays null is skipped" 'skipped: #8 unknown mergeable'
has "a child of another author is skipped" 'skipped: #9 other author'
has "a refused update is logged and the run goes on" 'failed: #10'
has "the run ends with its base" 'done: base main'
no_call "a child with conflicts gets no update call" 'pulls/6/update-branch'
no_call "a null mergeable gets no update call" 'pulls/8/update-branch'
no_call "another author's child gets no update call" 'pulls/9/update-branch'
no_call "a child on another base is never read" 'pulls/11'
if [ "$(grep -c 'pulls/8 --jq .mergeable' "$tmp/log")" = 5 ]; then
  echo "ok   a null mergeable is read 5 times"
else
  echo "FAIL a null mergeable is not read 5 times"; fail=1
fi
if [ "$code" = 0 ]; then echo "ok   a failed child never fails the run"
else echo "FAIL exit $code"; fail=1; fi
run "$PR" FAKE_LIST_FAIL=true
has "a failed list call is named in the log" 'failed: error at line'

# The skip list: each listed PR is skipped with no read and no update.
SKIP=5 run "$PR"
has "a listed child is skipped" 'skipped: #5 listed'
no_call "a listed child gets no update call" 'pulls/5/update-branch'
no_call "a listed child is never read" 'pulls/5 --jq .mergeable'
has "a listed run still logs a refused child" 'failed: #10'
SKIP="6, 9" run "$PR"
has "a comma and space list skips 6" 'skipped: #6 listed'
has "a comma and space list skips 9" 'skipped: #9 listed'
has "the list keeps the other children" 'updated: #5'
SKIP=05 run "$PR"
has "a leading zero in the list matches the PR" 'skipped: #5 listed'
no_call "a leading-zero entry gets no update call" 'pulls/5/update-branch'
no_call "a leading-zero entry is never read" 'pulls/5 --jq .mergeable'
SKIP=abc run "$PR"
if [ "$code" = 2 ] && [ "${out#*usage: update-base-children.sh}" != "$out" ]; then
  echo "ok   a bad skip entry exits 2 with usage"
else echo "FAIL bad skip entry: exit $code, got: $out"; fail=1; fi

# The launcher detaches the worker, which writes its lines to the log.
: >"$tmp/log"
out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=false \
  FAKE_ROWS= TMPDIR="$tmp" bash scripts/update-base-children.sh "$PR")
has "the launcher returns at once with its log" "started: log $tmp/"
log=$(printf '%s\n' "$out" | sed 's/^started: log //')
i=0
while [ $i -lt 50 ] && ! grep -q 'skipped: not merged' "$log" 2>/dev/null; do
  sleep 0.1; i=$((i + 1))
done
if grep -q 'skipped: not merged' "$log"; then
  echo "ok   the detached worker writes its result to the log"
else
  echo "FAIL the detached worker wrote no result"; fail=1
fi
# The launcher passes the skip list on to the detached worker.
: >"$tmp/log"
out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
  FAKE_ROWS="$ROWS" FAKE_LIST_FAIL=false TMPDIR="$tmp" \
  UPDATE_BASE_CHILDREN_WAIT=0 bash scripts/update-base-children.sh "$PR" 5)
log=$(printf '%s\n' "$out" | sed 's/^started: log //')
i=0
while [ $i -lt 50 ] && ! grep -q 'done: base' "$log" 2>/dev/null; do
  sleep 0.1; i=$((i + 1))
done
if grep -q 'skipped: #5 listed' "$log"; then
  echo "ok   the detached worker gets the skip list"
else
  echo "FAIL the detached worker ignored the skip list"; fail=1
fi
exit $fail
