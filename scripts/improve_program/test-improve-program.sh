#!/bin/sh
# Offline checks of scripts/improve_program/improve-program.sh. Stub gh and claude
# on PATH answer from FAKE_* variables and log each call, so no GitHub call and
# no model run happens.
cd "$(dirname "$0")/../.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
pids=
trap 'for p in $pids; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"' EXIT
PR=https://github.com/o/r/pull/7
S=scripts/improve_program/improve-program.sh
mkdir -p "$tmp/bin" "$tmp/with/program-improvement" "$tmp/without" \
  "$tmp/empty-home" "$tmp/token-home/.claude-actions"
echo tok >"$tmp/token-home/.claude-actions/oauth-token"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$GH_LOG"
case $FAKE_GH in
  ok) echo '{"name":"rein.json"}' ;;
  404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "gh: HTTP 500" >&2; exit 1 ;;
esac
STUB
cat >"$tmp/bin/claude" <<'STUB'
#!/bin/sh
echo "CONFIG=${CLAUDE_CONFIG_DIR:-none} TOKEN=${CLAUDE_CODE_OAUTH_TOKEN:-none} ARGS=$*" >>"$CLAUDE_LOG"
[ "$FAKE_CLAUDE" = fail ] && exit 1
sleep 5
STUB
cat >"$tmp/bin/rein" <<'STUB'
#!/bin/sh
echo "user  ${FAKE_PI}  program-improvement  x"
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/claude" "$tmp/bin/rein"

# check <name> <want> <gh mode> <modules dir> [home] [claude mode]: <want> is a
# shell pattern for the one line the script prints. A skip never starts claude.
check() {
  name=$1 want=$2 gh=$3 mods=$4 home=${5:-$tmp/empty-home} cl=${6:-ok} piv=${7:-0.1.2}
  : >"$tmp/claude.log"
  got=$(env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_OAUTH_TOKEN PATH="$tmp/bin:$PATH" GH_LOG="$tmp/gh.log" CLAUDE_LOG="$tmp/claude.log" \
    FAKE_GH=$gh FAKE_CLAUDE=$cl FAKE_PI=$piv REIN_NODE_MODULES=$mods HOME=$home TMPDIR="$tmp" \
    bash "$S" "$PR") || got="exit $?"
  case $got in
    $want) ;;
    *) echo "FAIL $name: want '$want' in: $got"; fail=1; return 1 ;;
  esac
  case $want in
    started*) ;;
    *) if [ "$cl" = ok ] && [ -s "$tmp/claude.log" ]; then
         echo "FAIL $name: claude was started on a skip"; fail=1; return 1
       fi ;;
  esac
  echo "ok   $name"
}

check "a repo with rein.json and program-improvement starts a run" \
  'started: pid*' ok "$tmp/with" || true
pid=${got#started: pid }
pid=${pid%%,*}
pids="$pids $pid"
if grep -qF -- "--model claude-haiku-5-5" "$tmp/claude.log" && grep -qF -- "pr=$PR" "$tmp/claude.log"; then
  echo "ok   the run is a Haiku session that gets the pull request"
else
  echo "FAIL the run is a Haiku session that gets the pull request: $(cat "$tmp/claude.log")"; fail=1
fi
# rein step is stateless: the prompt must send the answers back with --stdin.
if grep -qF -- "rein step --stdin --json" "$tmp/claude.log"; then
  echo "ok   the prompt sends the answers back with --stdin"
else
  echo "FAIL the prompt sends the answers back with --stdin: $(cat "$tmp/claude.log")"; fail=1
fi
# The headless run gets only the tools the program needs, no bare Bash.
if grep -qF -- "--allowedTools Bash(rein:*) Bash(gh:*) Bash(sh:*) Bash(python3:*) Read" "$tmp/claude.log"; then
  echo "ok   the run is limited to rein, gh, sh, python3 and Read"
else
  echo "FAIL the run is limited to rein, gh, sh, python3 and Read: $(cat "$tmp/claude.log")"; fail=1
fi
if grep -qF "CONFIG=none TOKEN=none" "$tmp/claude.log"; then
  echo "ok   no token file: no config or token is passed"
else
  echo "FAIL no token file: $(cat "$tmp/claude.log")"; fail=1
fi
check "a token file sets the owner's config and token" \
  'started: pid*' ok "$tmp/with" "$tmp/token-home" || true
pid=${got#started: pid }
pid=${pid%%,*}
pids="$pids $pid"
if grep -qF "CONFIG=$tmp/token-home/.claude-actions TOKEN=tok" "$tmp/claude.log"; then
  echo "ok   a token file sets CLAUDE_CONFIG_DIR and CLAUDE_CODE_OAUTH_TOKEN"
else
  echo "FAIL a token file sets the config and token: $(cat "$tmp/claude.log")"; fail=1
fi
check "a repo without rein.json is not started" \
  'skipped: not a rein program' 404 "$tmp/with"
check "a rein.json that cannot be read is skipped, not failed" \
  'skipped: rein.json unreadable' 500 "$tmp/with"
check "a missing program-improvement is skipped, not failed" \
  'skipped: program-improvement not installed' ok "$tmp/without"
check "a claude that exits at once is skipped, not reported as started" \
  'skipped: claude exited at start*' ok "$tmp/with" "" fail || true
check "a program-improvement older than 0.1.2 is skipped" \
  'skipped: program-improvement 0.1.1 is older than 0.1.2' ok "$tmp/with" "" ok 0.1.1 || true
check "a program-improvement of 0.1.10 is not older than 0.1.2" \
  'started: pid*' ok "$tmp/with" "$tmp/empty-home" ok 0.1.10 || true
pid=${got#started: pid }
pid=${pid%%,*}
pids="$pids $pid"
# A start deletes the run logs older than 7 days and keeps the newer ones.
runs="$tmp/logs-home/.cache/program-improvement/runs"
mkdir -p "$runs"
touch -t 202001010000 "$runs/old.log"
: >"$runs/new.log"
check "a start deletes the run logs older than 7 days" \
  'started: pid*' ok "$tmp/with" "$tmp/logs-home" || true
pid=${got#started: pid }
pid=${pid%%,*}
pids="$pids $pid"
if [ ! -e "$runs/old.log" ] && [ -e "$runs/new.log" ]; then
  echo "ok   the old run log is gone and the new one stays"
else
  echo "FAIL the run log cleanup"; fail=1
fi
out=$(bash "$S" nope 2>/dev/null) && code=0 || code=$?
if [ "$out" = "skipped: not a pull request link" ] && [ $code -eq 0 ]; then
  echo "ok   a bad link prints one skip and exits 0"
else
  echo "FAIL a bad link: exit $code, out: $out"; fail=1
fi
exit $fail
