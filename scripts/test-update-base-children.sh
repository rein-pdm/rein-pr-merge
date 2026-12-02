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
  *"state=open"*) printf '%s\n' "$FAKE_CHILDREN" ;;
  *" --jq .merged") echo "$FAKE_MERGED" ;;
  *" --jq .base.ref") echo main ;;
  *"pulls/5 --jq .mergeable") echo true ;;
  *"pulls/6 --jq .mergeable") echo false ;;
  *"pulls/8 --jq .mergeable") echo null ;;
  *"pulls/8/update-branch") echo "gh: HTTP 422" >&2; exit 1 ;;
  *"update-branch") exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# run <url> [VAR=value ...]: run the worker in the foreground.
run() {
  url=$1; shift
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_CHILDREN="$(printf '5\n6\n8\n')" UPDATE_BASE_CHILDREN_WORKER=1 "$@" \
    bash scripts/update-base-children.sh "$url" 2>&1)
  code=$?
}
# has <name> <text>: the last output holds the text.
has() {
  case $out in
    *"$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: want '$2', got: $out"; fail=1 ;;
  esac
}

PR=https://github.com/o/r/pull/7
run ""
has "no URL prints usage" 'usage: update-base-children.sh'
run "$PR" FAKE_MERGED=false
has "a PR that is not merged is skipped" 'skipped: not merged'
if grep -q update-branch "$tmp/log"; then
  echo "FAIL a PR that is not merged updated a branch"; fail=1
else echo "ok   a PR that is not merged updates no branch"; fi
run "$PR"
has "a clean child is updated" 'updated: #5'
has "a child with conflicts is skipped" 'skipped: #6 conflicts'
has "a refused update is logged and the run goes on" 'failed: #8'
has "the run ends with its base" 'done: base main'
if grep -q 'pulls/6/update-branch' "$tmp/log"; then
  echo "FAIL a child with conflicts was updated"; fail=1
else echo "ok   a child with conflicts gets no update call"; fi
[ "$code" = 0 ] && echo "ok   a failed child never fails the run" ||
  { echo "FAIL exit $code"; fail=1; }

: >"$tmp/log"
out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=false \
  FAKE_CHILDREN= TMPDIR="$tmp" bash scripts/update-base-children.sh "$PR")
has "the launcher returns at once with its log" "started: log $tmp/"
exit $fail
