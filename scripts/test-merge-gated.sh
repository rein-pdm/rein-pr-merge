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
printf '#!/bin/sh\necho false\n' >"$tmp/scripts/has-ci.sh"
printf '#!/bin/sh\nprintf "feat: x (#7)\\n\\nbody\\n"\n' >"$tmp/scripts/squash-message.sh"
chmod +x "$tmp/scripts"/*.sh
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "pr view "*"state,"*)
    echo x >>"$FAKE_DIR/views"
    [ -z "$VIEW_FAIL" ] || { echo "HTTP 500" >&2; exit 1; }
    echo "${VIEW_STATE:-OPEN} ${VIEW_HEAD:-$SHA}" ;;
  "pr view "*) echo "$SHA" ;;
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
PR=https://github.com/o/r/pull/7
run() { # run MODE [VAR=value ...]: one merge attempt, its output in out
  mode=$1
  shift
  rm -f "$tmp/calls" "$tmp/args" "$tmp/views"
  out=$(env PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" SHA=$SHA MODE="$mode" "$@" \
    bash "$tmp/scripts/merge-gated.sh" "$PR" "$SHA" 2>&1)
}
check() { # check NAME WANT_TEXT WANT_CALLS: WANT_TEXT starts the last output line
  last=$(printf '%s\n' "$out" | tail -n 1)
  case $last in
    "$2"*) ;;
    *) echo "FAIL $1: want '$2' as the last line, got: $out"; fail=1; return ;;
  esac
  if [ "$(cat "$tmp/calls")" = "$3" ]; then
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
exit $fail
