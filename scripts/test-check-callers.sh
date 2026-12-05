#!/bin/sh
# Offline checks of scripts/check-callers.sh. A stub rein and a stub gh on PATH
# answer from FAKE_* variables and log each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
# A caller whose folder name holds broken or nodep fails rein check.
cat >"$tmp/bin/rein" <<'STUB'
#!/bin/sh
echo "rein $*" >>"$LOG"
case "$2" in
  *noisy*) echo "notes: some error text"; echo "error: bad call"; exit 1 ;;
  *slow*) exec sleep 5 ;;
  *broken*|*nodep*) echo "error: missing argument \`owner_decision\` in call to \`@p\`"; exit 1 ;;
esac
echo "ok"
STUB
# gh lists FAKE_EXISTING as the open issues; FAKE_LIST=fail makes the list fail.
# FAKE_ADMIN answers the admin permission of a repo.
# A create records its --title and --body-file in $LOG.title and $LOG.body.
# FAKE_SLOW=<seconds> makes every call sleep that long, so a timeout fires.
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "gh $*" >>"$LOG"
[ -n "$FAKE_SLOW" ] && exec sleep "$FAKE_SLOW"
case "$*" in
  "api user --jq .login") echo "${FAKE_LOGIN-o}" ;;
  "issue list "*)
    [ "$FAKE_LIST" = fail ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_EXISTING" ;;
  "issue create "*)
    n=$(( $(cat "$LOG.n" 2>/dev/null || echo 0) + 1 ))
    echo "$n" >"$LOG.n"
    prev=""
    for a in "$@"; do
      case $prev in
        --title) echo "$a" >"$LOG.title" ;;
        --body-file) cp "$a" "$LOG.body" ;;
      esac
      prev=$a
    done
    echo "https://github.com/o/issue/$n" ;;
  "api repos/"*) echo "${FAKE_ADMIN-false}" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/rein" "$tmp/bin/gh"

# mkcaller <folder> <package.json text> <imported name>: a program folder with
# one .rein file that imports the name.
dir="$tmp/programs"
mkcaller() {
  mkdir -p "$dir/$1"
  printf '%s\n' "$2" >"$dir/$1/package.json"
  printf 'use run from "%s"\n' "$3" >"$dir/$1/main.rein"
}
mkcaller ok-caller '{"name":"ok-caller","repository":"github:o/ok-caller"}' p
mkcaller broken-caller '{"name":"broken-caller","repository":{"url":"https://github.com/o/broken.git"}}' p
mkcaller nodep-caller '{"name":"nodep-caller"}' p
mkcaller unrelated-broken '{"name":"unrelated-broken","repository":"o/unrelated"}' other
mkcaller sub-ok '{"name":"sub-ok","repository":"o/sub"}' p/tools
mkcaller @s/scoped-ok '{"name":"@s/scoped-ok","repository":"o/scoped"}' p
mkcaller p '{"name":"p","repository":"o/p"}' p
mkcaller broken-org-caller '{"name":"broken-org-caller","repository":"github:org/broken-org"}' p
mkdir -p "$dir/ok-caller/node_modules/dep" && printf 'use run from "p"\n' >"$dir/ok-caller/node_modules/dep/x.rein"

# run: check-callers.sh p 0.15.0 over $dir, with the FAKE_* values set by the
# case. Sets out (output) and code (exit code).
run() {
  : >"$tmp/log"
  rm -f "$tmp/log.n" "$tmp/log.title" "$tmp/log.body"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" REIN_PROGRAMS_DIR="$dir" \
    FAKE_EXISTING="$FAKE_EXISTING" FAKE_LIST="$FAKE_LIST" FAKE_LOGIN="${FAKE_LOGIN-o}" \
    FAKE_ADMIN="${FAKE_ADMIN-false}" \
    bash scripts/check-callers.sh p 0.15.0 2>&1)
  code=$?
}

# expect <name> <text>: the output holds text and the exit code is 0.
expect() {
  case $out in
    *"$2"*) [ "$code" = 0 ] && { echo "ok   $1"; return; } ;;
  esac
  echo "FAIL $1: want '$2' exit 0, got exit $code: $out"
  fail=1
}

# lacks <name> <text>: the output does not hold text.
lacks() {
  case $out in
    *"$2"*) echo "FAIL $1: output holds '$2'"; fail=1 ;;
    *) echo "ok   $1" ;;
  esac
}

# logged <name> <fixed text>: a call in the log holds text.
logged() {
  if grep -q -F -- "$2" "$tmp/log"; then echo "ok   $1"
  else echo "FAIL $1: no call with '$2'"; fail=1; fi
}

# notlogged <name> <fixed line>: no call in the log is exactly that line.
notlogged() {
  if grep -q -x -F -- "$2" "$tmp/log"; then echo "FAIL $1: call '$2' was made"; fail=1
  else echo "ok   $1"; fi
}

# creates <name> <count>: the log holds that many issue creates.
creates() {
  n=$(grep -c '^gh issue create' "$tmp/log")
  if [ "$n" = "$2" ]; then echo "ok   $1"
  else echo "FAIL $1: want $2 creates, got $n"; fail=1; fi
}

FAKE_EXISTING='[]'
FAKE_LIST=ok
run
expect "a caller that passes prints caller ok" 'caller ok: ok-caller'
expect "a broken caller prints its new issue" \
  'caller broken: broken-caller https://github.com/o/issue/1'
creates "a broken caller opens one issue" 1
logged_not() { if grep -qF -- "$2" "$tmp/log"; then echo "FAIL $1"; fail=1; else echo "ok   $1"; fi; }
logged_not "a nested node_modules import is not a caller" "rein check $dir/ok-caller/node_modules"
if [ "$(cat "$tmp/log.title")" = "Breaks after p v0.15.0" ]; then
  echo "ok   the issue has the exact title"
else
  echo "FAIL the issue title is '$(cat "$tmp/log.title")'"; fail=1
fi
if grep -q 'error: missing argument' "$tmp/log.body" &&
  grep -q 'p v0.15.0' "$tmp/log.body"; then
  echo "ok   the issue body holds the error lines and the release"
else
  echo "FAIL the issue body lacks the error lines or the release"; fail=1
fi
logged "the broken caller is checked with rein check" "rein check $dir/broken-caller/"
expect "a subpath import caller is checked" 'caller ok: sub-ok'
expect "a scoped caller is checked by its full name" 'caller ok: @s/scoped-ok'
logged "the scoped caller is checked with rein check" "rein check $dir/@s/scoped-ok/"
lacks "the @s folder itself prints no line" "caller check failed: @s"
lacks "a caller that does not import p is not reported" "unrelated-broken"
notlogged "a caller that does not import p is not checked" "rein check $dir/unrelated-broken/"
notlogged "the program itself is not checked" "rein check $dir/p/"
expect "a caller with no repository field prints caller check failed" \
  'caller check failed: nodep-caller no GitHub repository in package.json'
creates "a caller with no repository field opens no issue" 1

FAKE_EXISTING='[{"title":"Breaks after p v0.15.0 (old)","url":"https://github.com/o/broken/issues/3"}]'
run
expect "a near-miss title does not count as an open issue" \
  'caller broken: broken-caller https://github.com/o/issue/1'
creates "a near-miss title still opens an issue" 1

FAKE_EXISTING='[{"title":"Breaks after p v0.15.0","url":"https://github.com/o/broken/issues/9"}]'
run
expect "an existing open issue is reused and its url printed" \
  'caller broken: broken-caller https://github.com/o/broken/issues/9'
creates "an existing open issue is not duplicated" 0

FAKE_EXISTING=
FAKE_LIST=fail
run
expect "a failed issue search prints caller check failed" \
  'caller check failed: broken-caller gh issue list failed'
creates "a failed issue search opens no issue" 0

# A caller whose output holds a line with error but no error: keeps that line
# out of the issue body. Its own program directory keeps the body file unique.
noisy="$tmp/noisy"
mkdir -p "$noisy/noisy-caller"
printf '%s\n' '{"name":"noisy-caller","repository":"o/noisy"}' >"$noisy/noisy-caller/package.json"
printf 'use run from "p"\n' >"$noisy/noisy-caller/main.rein"
: >"$tmp/log"
rm -f "$tmp/log.n" "$tmp/log.title" "$tmp/log.body"
env PATH="$tmp/bin:$PATH" LOG="$tmp/log" REIN_PROGRAMS_DIR="$noisy" \
  FAKE_EXISTING='[]' FAKE_LIST=ok bash scripts/check-callers.sh p 0.15.0 >/dev/null 2>&1
if grep -q 'error: bad call' "$tmp/log.body" && ! grep -q 'some error text' "$tmp/log.body"; then
  echo "ok   the issue body holds only the lines with error:"
else
  echo "FAIL the issue body takes a line without error:"; fail=1
fi

# A run with a 2 s budget: a slow caller uses it up, so the callers after it are
# skipped without a rein check.
slow="$tmp/slow"
mkdir -p "$slow/a-slow" "$slow/b-ok" "$slow/c-broken"
for c in a-slow b-ok c-broken; do
  printf '{"name":"%s","repository":"o/%s"}\n' "$c" "$c" >"$slow/$c/package.json"
  printf 'use run from "p"\n' >"$slow/$c/main.rein"
done
: >"$tmp/log"
rm -f "$tmp/log.n" "$tmp/log.title" "$tmp/log.body"
out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" REIN_PROGRAMS_DIR="$slow" \
  FAKE_EXISTING='[]' FAKE_LIST=ok FAKE_LOGIN=o CHECK_CALLERS_BUDGET=2 \
  bash scripts/check-callers.sh p 0.15.0 2>&1)
code=$?
expect "a caller past the budget prints caller check skipped" \
  'caller check skipped: b-ok time budget'
expect "the last caller past the budget is skipped too" \
  'caller check skipped: c-broken time budget'
notlogged "a skipped caller runs no rein check" "rein check $slow/b-ok/"
expect "a rein check that times out prints caller check failed" \
  'caller check failed: a-slow rein check timed out'
creates "a timed out rein check opens no issue" 0

out=$(bash scripts/check-callers.sh p 2>&1)
code=$?
case $out in
  "usage: check-callers.sh <program-name> <version>"*)
    if [ "$code" = 2 ]; then echo "ok   bad arguments print usage and exit 2"
    else echo "FAIL bad arguments exit $code, want 2"; fail=1; fi ;;
  *) echo "FAIL bad arguments print '$out'"; fail=1 ;;
esac

FAKE_EXISTING='[]'
FAKE_LOGIN=someone-else
run
expect "a broken caller in another account's repo opens no issue" \
  'caller check failed: broken-caller not an own repo (o)'
FAKE_LOGIN=
run
expect "an unreadable login opens no issue" \
  'caller check failed: broken-caller cannot read the gh login'
FAKE_LOGIN=o

FAKE_EXISTING='[]'
FAKE_LIST=ok
FAKE_LOGIN=O
run
expect "a login in another case counts as own" \
  'caller broken: broken-caller https://github.com/o/issue/1'
creates "a login in another case opens an issue" 1
FAKE_LOGIN=o

FAKE_LOGIN=o
FAKE_ADMIN=true
FAKE_LIST=ok
run
expect "an org repo the account administers counts as own" \
  'caller broken: broken-org-caller https://github.com/o/issue/2'
creates "an administered org repo opens an issue" 2
FAKE_ADMIN=false
run
expect "a non-admin org repo is refused" \
  'caller check failed: broken-org-caller not an own repo (org)'
creates "a non-admin org repo opens no issue" 1

# A gh call that sleeps 10 s with a 2 s budget: its login read is cut at the
# budget, and the next caller finds no time left, so it makes no gh call.
gh_lag="$tmp/gh-lag"
mkdir -p "$gh_lag/x-broken" "$gh_lag/y-broken"
for c in x-broken y-broken; do
  printf '{"name":"%s","repository":"o/%s"}\n' "$c" "$c" >"$gh_lag/$c/package.json"
  printf 'use run from "p"\n' >"$gh_lag/$c/main.rein"
done
: >"$tmp/log"
start=$(date +%s)
out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" REIN_PROGRAMS_DIR="$gh_lag" \
  FAKE_SLOW=10 FAKE_EXISTING='[]' FAKE_LIST=ok CHECK_CALLERS_BUDGET=2 \
  bash scripts/check-callers.sh p 0.15.0 2>&1)
code=$?
elapsed=$(($(date +%s) - start))
expect "a gh call cut at the budget reports no login" \
  'caller check failed: x-broken cannot read the gh login'
expect "the caller after it is skipped for the budget" \
  'caller check skipped: y-broken time budget'
if [ "$(grep -c '^gh api user' "$tmp/log")" = 1 ]; then
  echo "ok   a skipped caller makes no gh call"
else
  echo "FAIL a skipped caller made a gh call"; fail=1
fi
if [ "$elapsed" -le 5 ]; then
  echo "ok   the run ends within the budget plus a few seconds"
else
  echo "FAIL the run took $elapsed s with a 2 s budget"; fail=1
fi

if [ "$fail" = 0 ]; then
  echo "all check-callers checks passed"
else
  echo "check-callers checks failed"
fi
exit "$fail"
