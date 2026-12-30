#!/usr/bin/env bash
# Check close-centy-issues.sh with a fake gh and a fake issue-creation: an open
# Centy issue named after Closes is commented on and closed, a closed one is
# left, another org's ref and a bare mention close nothing, and an unmerged PR
# is skipped. A failed call names itself, the run code and the rerun.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/ic/scripts"
cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
die() { echo "HTTP 500" >&2; exit 1; }
case "$1 $2" in
  "api user") [ "$FAIL" != user ] || die; echo me ;;
  *) [ "$FAIL" != read ] || die
    jq -n --arg s "$FAKE_STATE" --arg b "$FAKE_BODY" '{state:$s,body:$b}' ;;
esac
EOF2
cat >"$tmp/ic/scripts/issue.sh" <<'EOF2'
#!/bin/sh
[ "$FAIL" != "$1" ] || { echo "HTTP 500" >&2; exit 1; }
case "$1" in
  view) case "$2" in *"/$FAKE_CLOSED") echo '{"state":"CLOSED"}' ;;
    *) jq -n --arg c "$FAKE_COMMENT" '{state:"OPEN",comments:[{body:$c}]}' ;; esac ;;
  comment) cat >"$FAKE_LOG.body"; echo "comment $2" >>"$FAKE_LOG" ;;
  close) echo "close $2" >>"$FAKE_LOG" ;;
esac
EOF2
chmod +x "$tmp/bin/gh" "$tmp/ic/scripts/issue.sh"

# check <name> <want> <want-log> [FAKE_VAR=value ...]
check() {
  local name=$1 want=$2 want_log=$3 out got_log
  shift 3
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" REIN_ISSUE_CREATION="$tmp/ic" \
    FAKE_LOG="$tmp/log" FAKE_STATE=MERGED FAKE_BODY= FAKE_CLOSED=0 \
    FAKE_COMMENT= FAIL= CLAUDE_CODE_SESSION_ID=rc "$@" \
    bash scripts/close-centy-issues.sh https://github.com/o/r/pull/1 2>/dev/null)
  got_log=$(tr '\n' ' ' <"$tmp/log" | sed 's/ $//')
  if [ "$out" = "$want" ] && [ "$got_log" = "$want_log" ]; then echo "ok   $name"; else
    echo "FAIL $name: want [$want] [$want_log], got [$out] [$got_log]"; fail=1; fi
}

C=https://github.com/o/.centy/issues
check "no Centy ref: none" none "" FAKE_BODY="Closes #3"
check "Closes a Centy link: commented, then closed" "closed $C/5" \
  "comment $C/5 close $C/5" FAKE_BODY="Fixes a bug.
Closes $C/5"
check "owner/.centy#N closes too" "closed $C/7" "comment $C/7 close $C/7" \
  FAKE_BODY="resolves o/.centy#7"
check "a closed one is left" none "" FAKE_BODY="Closes $C/5" FAKE_CLOSED=5
check "a bare mention closes nothing" none "" FAKE_BODY="See $C/5"
check "another org's ref closes nothing" none "" \
  FAKE_BODY="Closes https://github.com/x/.centy/issues/5"
check "#5 never closes #55" "closed $C/55" "comment $C/55 close $C/55" \
  FAKE_BODY="Closes $C/55"
check "an unmerged PR is skipped" "skipped: not merged" "" FAKE_STATE=OPEN \
  FAKE_BODY="Closes $C/5"

body=$(cat "$tmp/log.body")
if [ "$body" = "🤖 me's Agent: fixed by https://github.com/o/r/pull/1, merged." ]; then
  echo "ok   the comment names the owner"
else
  echo "FAIL the comment names the owner: got [$body]"; fail=1
fi
check "a PR already named in a comment is not posted twice" "closed $C/5" \
  "close $C/5" FAKE_BODY="Closes $C/5" \
  FAKE_COMMENT="Fixed by https://github.com/o/r/pull/1, merged."

end="Run code: rc. Fix the cause, then rerun: close-centy-issues.sh https://github.com/o/r/pull/1"
check "a failed read says so" \
  "failed: cannot read https://github.com/o/r/pull/1 (gh pr view): HTTP 500. $end" \
  "" FAIL=read
check "a failed view says so" "failed: cannot view $C/5: HTTP 500. $end" "" \
  FAKE_BODY="Closes $C/5" FAIL=view
check "a failed owner read posts nothing" \
  "failed: cannot read the owner name (gh api user): HTTP 500. $end" "" \
  FAKE_BODY="Closes $C/5" FAIL=user
check "a failed comment does not close" \
  "failed: cannot comment on $C/5: HTTP 500. $end" "" \
  FAKE_BODY="Closes $C/5" FAIL=comment
check "a failed close says so" "failed: cannot close $C/5: HTTP 500. $end" \
  "comment $C/5" FAKE_BODY="Closes $C/5" FAIL=close
check "a missing issue.sh says so" \
  "failed: cannot view $C/5: issue-tracker: no $tmp/none/scripts/issue.sh. Install an issue-creation release that ships it. Run code: rc. $end" \
  "" FAKE_BODY="Closes $C/5" REIN_ISSUE_CREATION="$tmp/none"

[ "$fail" -eq 0 ] && echo "all ok" || { echo "some checks failed"; exit 1; }
