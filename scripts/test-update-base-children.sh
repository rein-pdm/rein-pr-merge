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
  *"view 9 --repo "*"--json author"*) echo stranger ;;
  *"--json author"*) echo me ;;
  "search prs"*) echo 0 ;;
  *"people.json"*) echo "gh: HTTP 404" >&2; exit 1 ;;
  *" --jq .merged") echo "$FAKE_MERGED" ;;
  *" --jq .base.ref") echo main ;;
  "api repos/o/r --jq .default_branch")
    [ "$FAKE_DEFAULT_FAIL" = true ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo main ;;
  *"/branches/feat%2Fprot --jq .protected") echo true ;;
  *"/branches/feat%2Fdown --jq .protected") echo "gh: HTTP 500" >&2; exit 1 ;;
  *"/branches/"*" --jq .protected") echo false ;;
  *"pulls/5 --jq .mergeable"|*"pulls/10 --jq .mergeable"|*"pulls/18 --jq .mergeable"|*"pulls/20 --jq .mergeable") echo true ;;
  *"pulls/6 --jq .mergeable") echo false ;;
  *"pulls/8 --jq .mergeable") echo null ;;
  *"/issues/"*"/comments"*)
    n=$(printf '%s' "$*" | sed 's|.*/issues/\([0-9]*\)/comments.*|\1|')
    if [ -f "$FIX/fail-$n" ]; then echo "gh: HTTP 500" >&2; exit 1; fi
    cat "$FIX/comments-$n" 2>/dev/null || echo '[]' ;;
  *"pulls/10/update-branch") echo "gh: HTTP 422" >&2; exit 1 ;;
  *"update-branch") exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# 5 clean, 6 conflicts, 8 mergeable never known, 9 other author,
# 10 refused by GitHub, 11 on another base, 12 head is the default branch,
# 13 head is the base of PR 14, 15 protected head, 16 fork head,
# 17 head whose protection read fails, 18 head is the base of PR 19 (a
# stacked parent or a promotion head: skipped), 20 head repo in another
# letter case, 21 head named Staging (any letter case).
# Row fields: number, base, head, head repo.
ROWS="$(printf '%s\n' \
  '5	main	feat/a	o/r' '6	main	feat/b	o/r' '8	main	feat/c	o/r' \
  '9	main	feat/d	o/r' '10	main	feat/e	o/r' '11	dev	feat/f	o/r' \
  '12	main	main	o/r' '13	main	staging	o/r' '14	staging	feat/g	o/r' \
  '15	main	feat/prot	o/r' '16	main	feat/fork	x/r' '17	main	feat/down	o/r' \
  '18	main	feat/parent	o/r' '19	feat/parent	feat/kid	o/r' '20	main	feat/case	O/R' '21	main	Staging	o/r')"

# run <url> [VAR=value ...]: run the worker in the foreground. No session id
# is set unless the test sets one.
run() {
  url=$1; shift
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_ROWS="$ROWS" FAKE_LIST_FAIL=false UPDATE_BASE_CHILDREN_WORKER=1 \
    UPDATE_BASE_CHILDREN_WAIT=0 FIX="$tmp" REIN_SESSION_ID= \
    CLAUDE_SESSION_ID= CLAUDE_CODE_SESSION_ID= "$@" \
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
has "a child with conflicts is reported as a conflict" 'conflict: #6'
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
SKIP="5," run "$PR"
has "a trailing separator in the list still skips 5" 'skipped: #5 listed'
SKIP=12345678901 run "$PR"
if [ "$code" = 2 ]; then echo "ok   a number over 9 digits exits 2"
else echo "FAIL long number: exit $code"; fail=1; fi
SKIP=abc run "$PR"
if [ "$code" = 2 ] && [ "${out#*usage: update-base-children.sh}" != "$out" ]; then
  echo "ok   a bad skip entry exits 2 with usage"
else echo "FAIL bad skip entry: exit $code, got: $out"; fail=1; fi
unset SKIP

# claims <child> <json array of comment bodies>: the comments of a child.
claims() { printf '%s' "$2" >"$tmp/comments-$1"; }
# held <session> <until>: a claim of that session until a time.
held() {
  printf '["🤖 Claimed by agent agent (session %s, host h, code session %s) until %s (20 min). Reason: handle the pull request."]' "$1" "$1" "$2"
}
rm -f "$tmp"/comments-* "$tmp"/fail-*
claims 5 "$(held S1 2099-01-01T00:00:00Z)"
run "$PR" REIN_SESSION_ID=S2
has "a child claimed by another active session is skipped" 'skipped: #5 claimed'
no_call "a claimed child gets no update call" 'pulls/5/update-branch'
run "$PR" REIN_SESSION_ID=S1
has "a child claimed by this session is updated" 'updated: #5'
run "$PR"
has "an active claim with no session id is skipped" 'skipped: #5 claimed'
claims 5 "$(held S1 2000-01-01T00:00:00Z)"
run "$PR" REIN_SESSION_ID=S2
has "a child with an expired claim of another session is updated" 'updated: #5'
claims 5 "$(held S1 2099-01-01T00:00:00Z | sed 's/\]$/,"🤖 Released by session S1 (code session S1)"]/')"
run "$PR" REIN_SESSION_ID=S2
has "a child whose claim was released is updated" 'updated: #5'
claims 5 '["🤖 Claimed by agent agent (session R1, host h, code session C1) until 2099-01-01T00:00:00Z (20 min). Reason: handle the pull request."]'
run "$PR" CLAUDE_CODE_SESSION_ID=C1
has "a claim whose code session is this run's counts as mine" 'updated: #5'
run "$PR" CLAUDE_CODE_SESSION_ID=C2
has "a claim of another code session is skipped" 'skipped: #5 claimed'
claims 5 '["🤖 Claimed by agent agent until 2099-01-01T00:00:00Z (20 min)."]'
run "$PR"
has "an active claim with no readable session and no session id is skipped" 'skipped: #5 claimed'
touch "$tmp/fail-5"
run "$PR" REIN_SESSION_ID=S2
has "a child whose comments cannot be read is skipped" 'skipped: #5 claim unreadable'
no_call "an unreadable child gets no update call" 'pulls/5/update-branch'

rm -f "$tmp"/comments-* "$tmp"/fail-*
run "$PR"
has "a head that is the default branch is skipped" 'skipped: #12 long-lived head main'
has "a long-lived branch name is skipped" 'skipped: #13 long-lived head staging'
has "a head that is the base of another open PR is skipped" 'skipped: #18 long-lived head feat/parent'
has "a head repo in another letter case is not a fork" 'updated: #20'
has "a long-lived name in another letter case is skipped" 'skipped: #21 long-lived head Staging'
has "a protected head is skipped" 'skipped: #15 long-lived head feat/prot'
has "a head whose protection read fails is skipped" 'skipped: #17 long-lived head feat/down'
has "a fork head is skipped" 'skipped: #16 fork head'
no_call "a skipped long-lived or fork head gets no update call" 'pulls/1[2-7]/update-branch'
has "a clean child still updates beside them" 'updated: #5'
run "$PR" FAKE_DEFAULT_FAIL=true
has "an unreadable default branch skips with its own cause" 'skipped: #5 default branch unreadable'
no_call "an unreadable default branch updates nothing" 'update-branch'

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
exit $fail
