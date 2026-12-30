#!/bin/sh
# Offline checks of scripts/delete-merged-branch.sh. A stub gh on PATH answers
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
  *"state=open"*) printf '%s\n' "$FAKE_OPEN" ;;
  *"head.repo.full_name"*) printf '%s\n' "$FAKE_HEAD_REPO" ;;
  *" --jq .merged")
    [ "$FAKE_MERGED" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_MERGED" ;;
  *" --jq .head.ref") echo "$FAKE_REF" ;;
  *" --jq .base.ref") echo "$FAKE_BASE" ;;
  *" --jq .default_branch") echo "$FAKE_DEFAULT" ;;
  *"git/ref/heads/"*)
    case "$FAKE_REF_STATE" in
      gone) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      error) echo "gh: HTTP 500" >&2; exit 1 ;;
    esac ;;
  *"pr comment"*)
    [ "$FAKE_COMMENT_FAIL" = true ] && { echo "gh: Forbidden" >&2; exit 1; }
    exit 0 ;;
  *"-X PATCH"*) exit 0 ;;
  *"-X DELETE"*)
    [ "$FAKE_DELETE_FAIL" = true ] && { echo "gh: Forbidden" >&2; exit 1; }
    exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

PR=https://github.com/o/r/pull/7
# Rows are number and base branch. Children on feat/x are based on the ref.
ONE_CHILD="$(printf '5\tfeat/x\n6\tmain\n')"
TWO_CHILDREN="$(printf '5\tfeat/x\n6\tmain\n7\tfeat/x\n')"
NO_CHILD=""

# check <name> <text the output must hold> <exit code> <url> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_HEAD_REPO=o/r FAKE_REF=feat/x FAKE_BASE=main FAKE_DEFAULT=main \
    FAKE_OPEN="$NO_CHILD" \
    FAKE_REF_STATE=present FAKE_COMMENT_FAIL=false FAKE_DELETE_FAIL=false \
    "$@" bash scripts/delete-merged-branch.sh "$url" 2>&1)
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

# no_write <name>: the last call made no PATCH and no DELETE.
no_write() {
  if grep -q -- '-X' "$tmp/log"; then
    echo "FAIL $1: a write call was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# comments: the number of comment calls in the last run.
comments() {
  grep -c 'pr comment' "$tmp/log" || true
}

check "no URL prints usage and exits 2" 'usage: delete-merged-branch.sh' 2 ""
check "a non-PR URL prints usage and exits 2" 'usage: delete-merged-branch.sh' 2 \
  "https://example.com/x"
check "owner/repo#N is accepted" 'skipped: not merged' 0 "o/r#7" \
  FAKE_MERGED=false
check "a bad owner/repo#N prints usage and exits 2" \
  'usage: delete-merged-branch.sh' 2 "o/r#x"
check "a PR that is not merged is skipped" 'skipped: not merged' 0 "$PR" \
  FAKE_MERGED=false
no_write "a PR that is not merged makes no write"
check "an API error on the merged read fails" 'failed:' 1 "$PR" FAKE_MERGED=error
check "a fork head is skipped" 'skipped: fork branch' 0 "$PR" FAKE_HEAD_REPO=x/y
no_write "a fork head makes no write"
check "a null head repo is skipped as a fork" 'skipped: fork branch' 0 "$PR" \
  FAKE_HEAD_REPO=
check "the default branch is skipped" 'skipped: default branch' 0 "$PR" FAKE_REF=main
no_write "the default branch makes no write"
check "a branch already gone is reported" 'deleted: already gone' 0 "$PR" \
  FAKE_REF_STATE=gone
no_write "a branch already gone makes no write"
check "a non-404 read of the branch fails" 'failed: read feat/x' 1 "$PR" \
  FAKE_REF_STATE=error

# An open child on the branch: the branch is kept, the child is noted, and
# the child is never retargeted.
check "an open child on the branch is a stacked child, not deleted" \
  'skipped: stacked child #5 needs pr-split restack' 0 "$PR" FAKE_OPEN="$ONE_CHILD"
no_write "a stacked child makes no PATCH and no DELETE"
if [ "$(comments)" = 1 ] &&
  grep -qF 'pr comment https://github.com/o/r/pull/5 --body' "$tmp/log" &&
  grep -qF '🤖 Parent PR #7 merged. Its branch feat/x is not deleted.' "$tmp/log" &&
  grep -qF 'needs a restack with pr-split before merge' "$tmp/log" &&
  ! grep -q 'pulls/6' "$tmp/log"; then
  echo "ok   the stacked child gets one note: merged PR, kept branch, pr-split"
else
  echo "FAIL the note on the stacked child is wrong: $(cat "$tmp/log")"; fail=1
fi
check "the stacked child prints a restack line" 'restack: #5 needs pr-split' 0 "$PR" \
  FAKE_OPEN="$ONE_CHILD"

# A stacked child stays on its base: the merged PR was based on feat/parent,
# so the child must not move there.
check "a stacked child is not moved to the merged PR's base" \
  'skipped: stacked child #5 needs pr-split restack' 0 "$PR" FAKE_OPEN="$ONE_CHILD" \
  FAKE_BASE=feat/parent
if ! grep -q -- 'base=' "$tmp/log" && ! grep -q -- '-X' "$tmp/log"; then
  echo "ok   no base is set on the stacked child, and nothing is written"
else
  echo "FAIL the stacked child was moved or written to"; fail=1
fi

check "two children: the result names the first and counts the rest" \
  'skipped: stacked child #5 needs pr-split restack, and 1 more' 0 "$PR" \
  FAKE_OPEN="$TWO_CHILDREN"
if [ "$(comments)" = 2 ] &&
  grep -qF 'pr comment https://github.com/o/r/pull/5 --body' "$tmp/log" &&
  grep -qF 'pr comment https://github.com/o/r/pull/7 --body' "$tmp/log" &&
  ! grep -q 'pulls/6' "$tmp/log"; then
  echo "ok   two children get one note each, and the branch child 6 is left alone"
else
  echo "FAIL two children did not get one note each: $(cat "$tmp/log")"; fail=1
fi
no_write "two children make no PATCH and no DELETE"

check "a failed note fails and does not delete" \
  'failed: note on #5: gh: Forbidden' 1 "$PR" FAKE_OPEN="$ONE_CHILD" \
  FAKE_COMMENT_FAIL=true
if grep -q -- '-X' "$tmp/log"; then
  echo "FAIL a failed note still wrote to GitHub"; fail=1
else
  echo "ok   a failed note never retargets or deletes the branch"
fi

# No open child: the branch is deleted as before, with no note.
check "no open child: the branch is deleted alone" 'deleted: feat/x' 0 "$PR"
if [ "$(comments)" = 0 ]; then
  echo "ok   no open child posts no note"
else
  echo "FAIL no open child should post no note"; fail=1
fi

check "a failed delete fails" 'failed: delete feat/x' 1 "$PR" FAKE_DELETE_FAIL=true
exit $fail
