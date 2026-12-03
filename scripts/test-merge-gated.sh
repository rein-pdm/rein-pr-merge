#!/bin/sh
# Offline checks of scripts/merge-gated.sh: the one retry of the merge call.
# A stub gh on PATH answers from MODE; fake has-ci and squash-message scripts
# sit beside a copy of the merge script, so no GitHub call is made.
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
  "pr view "*) echo "$SHA" ;;
  "pr merge "*)
    n=$(($(cat "$FAKE_DIR/calls" 2>/dev/null || echo 0) + 1))
    echo $n >"$FAKE_DIR/calls"
    case "$MODE" in
      flaky) [ $n -eq 1 ] && { echo "HTTP 401: Requires authentication" >&2; exit 1; } ;;
      server) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;;
      refused) echo "X Pull request is not mergeable (HTTP 405)" >&2; exit 1 ;;
    esac
    exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

SHA=0123456789abcdef0123456789abcdef01234567
PR=https://github.com/o/r/pull/7
run() { # run MODE: one merge attempt, its output in out
  rm -f "$tmp/calls"
  out=$(env PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" SHA=$SHA MODE="$1" \
    bash "$tmp/scripts/merge-gated.sh" "$PR" "$SHA" 2>&1)
}
check() { # check NAME WANT_TEXT WANT_CALLS
  case $out in
    *"$2"*) ;;
    *) echo "FAIL $1: want '$2' in: $out"; fail=1; return ;;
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
exit $fail
