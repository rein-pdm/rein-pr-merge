#!/bin/sh
# Offline checks of scripts/merge-gated.sh: the one retry of the merge call and
# the merged check after a 5xx. A stub gh on PATH answers from MODE, VIEW_STATE
# and VIEW_HEAD; fake has-ci and squash-message scripts sit beside a copy of
# the merge script, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/scripts"
cp scripts/merge-gated.sh scripts/pr-url.sh "$tmp/scripts/"
printf '#!/bin/sh\necho "${HAS_CI:-false}"\n' >"$tmp/scripts/has-ci.sh"
printf '#!/bin/sh\nprintf "feat: x (#7)\\n\\nbody\\n"\n' >"$tmp/scripts/squash-message.sh"
chmod +x "$tmp/scripts"/*.sh
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "pr view "*"state,"*)
    echo x >>"$FAKE_DIR/views"
    [ -z "$VIEW_FAIL" ] || { echo "HTTP 500" >&2; exit 1; }
    echo "${VIEW_STATE:-OPEN} ${VIEW_HEAD:-$SHA}" ;;
  "pr view "*"headRefName"*) echo "${HEAD_REF:-feat/x} ${HEAD_OWNER:-o} ${HEAD_NAME:-r}" ;;
  "pr view "*"baseRefName"*) echo "${BASE:-main}" ;;
  "pr view "*"mergeStateStatus"*) echo "${MERGE_STATE:-BEHIND}" ;;
  "pr view "*"headRefOid"*)
    if [ -e "$FAKE_DIR/synced" ]; then echo "$NEW"; else echo "$SHA"; fi ;;
  "pr view "*) echo "$SHA" ;;
  "repo view "*) echo "${DEFAULT:-main}" ;;
  "pr checks "*) echo "${CHECKS_JSON:-[]}"; exit "${CHECKS_RC:-0}" ;;
  "api user"*) echo o ;;
  "api --paginate "*) echo "$MARKER_AT" ;;
  "api repos/"*"/commits/"*) echo "${HEAD_AT:-2026-12-05T09:00:00Z}" ;;
  "api -X PUT "*)
    echo "$*" >>"$FAKE_DIR/puts"
    [ -z "$SYNC_FAIL" ] || { echo "HTTP 422" >&2; exit 1; }
    touch "$FAKE_DIR/synced"
    exit 0 ;;
  "pr merge "*)
    echo "$*" >>"$FAKE_DIR/args"
    n=$(($(cat "$FAKE_DIR/calls" 2>/dev/null || echo 0) + 1))
    echo $n >"$FAKE_DIR/calls"
    case "$MODE" in
      flaky) [ $n -eq 1 ] && { echo "HTTP 401: Requires authentication" >&2; exit 1; } ;;
      server) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;;
      mixed)
        if [ $n -eq 1 ]; then echo "HTTP 502: Bad Gateway" >&2
        else echo "X Pull request is already merged (HTTP 405)" >&2; fi
        exit 1 ;;
      refused) echo "X Pull request is not mergeable (HTTP 405)" >&2; exit 1 ;;
    esac
    exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

SHA=0123456789abcdef0123456789abcdef01234567
OTHER=ffffffffffffffffffffffffffffffffffffffff
NEW=1111111111111111111111111111111111111111
PR=https://github.com/o/r/pull/7
run() { # run MODE [VAR=value ...]: one merge attempt, its output in out
  mode=$1
  shift
  rm -f "$tmp/calls" "$tmp/args" "$tmp/views" "$tmp/puts" "$tmp/synced"
  out=$(env PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" SHA=$SHA NEW=$NEW MODE="$mode" "$@" \
    bash "$tmp/scripts/merge-gated.sh" "$PR" "$SHA" 2>&1)
}
check() { # check NAME WANT_TEXT WANT_CALLS: WANT_TEXT starts the last output line
  last=$(printf '%s\n' "$out" | tail -n 1)
  case $last in
    "$2"*) ;;
    *) echo "FAIL $1: want '$2' as the last line, got: $out"; fail=1; return ;;
  esac
  if [ "$(cat "$tmp/calls" 2>/dev/null || echo 0)" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: $(cat "$tmp/calls") merge calls, want $3"; fail=1
  fi
}

run flaky;   check "a 401 is retried once, then it merges" merged 2
run server;  check "a 502 is retried once, then it is refused" refused 2
run refused; check "a GitHub refusal is not retried" refused 1
if [ -e "$tmp/views" ]; then
  echo "FAIL a GitHub refusal reads the PR state"; fail=1
else
  echo "ok   a GitHub refusal reads no PR state"
fi
run server VIEW_STATE=MERGED
check "a 502, then the PR merged at the pinned head, reports merged" merged 2
run server VIEW_STATE=MERGED VIEW_HEAD=$OTHER
check "a 502, then the PR merged at another head, is refused" refused 2
run mixed VIEW_STATE=MERGED
check "a 502, then 405 already merged, with the PR merged at the pin, reports merged" merged 2
run mixed VIEW_STATE=MERGED VIEW_HEAD=$OTHER
check "a 502, then 405 already merged, with the PR merged at another head, is refused" refused 2
run server VIEW_FAIL=1
check "a 502, then the PR cannot be read, is unknown, not refused" unknown 2
pins=$(grep -c -- "--match-head-commit $SHA" "$tmp/args")
if [ "$pins" = 2 ]; then
  echo "ok   the merge and its retry both keep the head pin"
else
  echo "FAIL the head pin is on $pins of 2 merge calls"; fail=1
fi
# The base check: only the default branch takes the merge.
run none BASE=feat/parent
check "a stacked part on another base is refused before any merge" "refused: base feat/parent" 0
run none DEFAULT=develop BASE=develop
check "a PR on the default branch develop merges" merged 1
run none DEFAULT=develop BASE=main
check "a PR on main is refused when develop is the default" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x
check "a promotion PR from this repo into main merges" merged 1
case $out in
  *"promotion: merging release/promote-x into main"*) echo "ok   the promotion line names the head and base" ;;
  *) echo "FAIL the promotion line is missing: $out"; fail=1 ;;
esac
run none DEFAULT=develop BASE=master HEAD_REF=release/promote-x
check "a promotion PR into master merges" merged 1
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x HEAD_OWNER=fork
check "a promotion PR from a fork is refused" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x HEAD_NAME=other
check "a promotion PR from another repo of the same owner is refused" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=feature/x
check "a feature head into main is refused" "refused: base main" 0
run none DEFAULT=develop BASE=feat/y HEAD_REF=release/promote-x
check "a promotion head into another base is refused" "refused: base feat/y" 0
run none BASE=feat/y HEAD_REF=feat/part
check "a stacked part with base feat/y is refused" "refused: base feat/y" 0
# A merge refused as not mergeable syncs the branch, then the head must be read again.
run refused NEW=$NEW
check "not mergeable: the branch is synced and the new head is named" "refused: synced with the base; the head is now $NEW" 1
if [ "$(grep -c 'update-branch' "$tmp/puts")" = 1 ]; then
  echo "ok   not mergeable calls the update-branch API once"
else
  echo "FAIL not mergeable does not call update-branch once"; fail=1
fi
run refused NEW=$SHA
check "not mergeable: a sync that leaves the head is refused" "refused: not mergeable at $SHA" 1
run refused SYNC_FAIL=1
check "not mergeable: a failed sync is refused" "refused: not mergeable, and the sync with the base failed" 1
run refused MERGE_STATE=BLOCKED
check "not mergeable and blocked by policy: nothing is synced" "refused: not mergeable (BLOCKED)" 1
if [ -e "$tmp/puts" ]; then echo "FAIL a blocked PR is synced"; fail=1; else echo "ok   a blocked PR gets no update-branch call"; fi
# FidesLayer validation as the only red check: pr-handling's owner-rule marker decides.
RED_VALIDATION='[{"name":"validation","bucket":"fail"}]'
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=2026-12-05T10:00:00Z
check "a red validation check with the owner marker after the head merges" merged 1
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=
check "a red validation check without the owner marker is refused" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=2026-12-05T08:00:00Z
check "an owner marker older than the head does not count" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=1 MARKER_AT=2026-12-05T10:00:00Z \
  CHECKS_JSON='[{"name":"validation","bucket":"fail"},{"name":"unit","bucket":"fail"}]'
check "a red check other than validation is refused even with the marker" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=0 CHECKS_JSON='[{"name":"validation","bucket":"pass"}]'
check "all checks green merges without any marker" merged 1
exit $fail
