#!/bin/sh
# Offline checks of scripts/improve-program.sh. A stub gh and a stub rein on
# PATH answer from FAKE_* variables and log each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
PR=https://github.com/o/r/pull/7
mkdir -p "$tmp/bin" "$tmp/with/program-improvement" "$tmp/without"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
[ "$FAKE_TOPIC" = fail ] && { echo "gh: HTTP 500" >&2; exit 1; }
echo "$FAKE_TOPIC"
STUB
cat >"$tmp/bin/rein" <<'STUB'
#!/bin/sh
echo "$*" >>"$REIN_LOG"
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/rein"

# check <name> <want> <topic> <modules dir>: <want> is a shell pattern for the
# one line the script prints. No rein call may start on a skip.
check() {
  name=$1 want=$2 topic=$3 mods=$4
  : >"$tmp/rein.log"
  got=$(PATH="$tmp/bin:$PATH" LOG="$tmp/gh.log" REIN_LOG="$tmp/rein.log" \
    FAKE_TOPIC=$topic REIN_NODE_MODULES=$mods TMPDIR="$tmp" \
    bash scripts/improve-program.sh "$PR") || got="exit $?"
  case $got in
    $want) ;;
    *) echo "FAIL $name: want '$want' in: $got"; fail=1; return ;;
  esac
  case $want in
    started*) ;;
    *) [ -s "$tmp/rein.log" ] && { echo "FAIL $name: rein was called on a skip"; fail=1; return; } ;;
  esac
  echo "ok   $name"
}

check "a rein program with program-improvement installed starts it" \
  'started: log*' true "$tmp/with"
# The run is detached, so wait for its rein call before the check.
i=0
while [ ! -s "$tmp/rein.log" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
if [ "$(cat "$tmp/rein.log")" = "start program-improvement --input pr=$PR" ]; then
  echo "ok   the start passes the pull request as pr"
else
  echo "FAIL the start passes the pull request as pr: $(cat "$tmp/rein.log")"; fail=1
fi
check "a repo without the topic is not started" \
  'skipped: not a rein program' false "$tmp/with"
check "a missing program-improvement is skipped, not failed" \
  'skipped: program-improvement not installed' true "$tmp/without"
check "an unreadable topic list is skipped, not failed" \
  'skipped: topics unreadable' fail "$tmp/with"
bash scripts/improve-program.sh nope >/dev/null 2>&1
if [ $? -eq 2 ]; then echo "ok   a bad link is refused"; else echo "FAIL a bad link is refused"; fail=1; fi
exit $fail
