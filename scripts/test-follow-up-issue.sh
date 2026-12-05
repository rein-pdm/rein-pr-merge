#!/bin/sh
# Offline checks of scripts/follow-up-issue.sh. A stub gh on PATH answers from
# JSON files in a temp dir, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "issue list "*) [ -z "$FAIL_LIST" ] || { echo "HTTP 500" >&2; exit 1; }; cat "$FAKE_DIR/issues.json" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

PR=https://github.com/o/r/pull/12
# find <pr-ref>: run follow-up-issue.sh with the stub gh. Sets out and code.
find_issue() {
  out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" bash scripts/follow-up-issue.sh "$1" 2>/dev/null)
  code=$?
}
check() {
  if [ "$out" = "$2" ] && [ "$code" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want '$2' exit $3, got '$out' exit $code"; fail=1
  fi
}

# By title: the issue for #12 has the exact title, under a body with no source.
cat >"$tmp/issues.json" <<'JSON'
[{"url":"https://github.com/o/r/issues/3","title":"Bug in login","body":"x"},
 {"url":"https://github.com/o/r/issues/20","title":"Review follow-ups for #12","body":"- [ ] a"}]
JSON
find_issue "$PR"
check "a title match finds the issue" "existing https://github.com/o/r/issues/20" 0

# By source: another title, but a body line is exactly the PR URL. A CRLF line
# end still matches.
printf '%s\n' '[{"url":"https://github.com/o/r/issues/21","title":"Something else","body":"Intro\r\nFound in review of https://github.com/o/r/pull/12\r\n- [ ] a"}]' >"$tmp/issues.json"
find_issue "$PR"
check "a source line match finds the issue" "existing https://github.com/o/r/issues/21" 0

# #1 never matches #12: the title of #12 is not a match for #1.
find_issue "https://github.com/o/r/pull/1"
check "#1 does not match the title of #12" "none" 0
printf '%s\n' '[{"url":"https://github.com/o/r/issues/23","title":"Review follow-ups for #1","body":""}]' >"$tmp/issues.json"
find_issue "$PR"
check "#12 does not match the title of #1" "none" 0

# A source line that only contains the URL inside other text does not match.
printf '%s\n' '[{"url":"https://github.com/o/r/issues/22","title":"Other","body":"See Found in review of https://github.com/o/r/pull/12 later"}]' >"$tmp/issues.json"
find_issue "$PR"
check "a URL inside other text does not match" "none" 0

printf '%s\n' '[]' >"$tmp/issues.json"
find_issue "$PR"
check "no open issue prints none" "none" 0

find_issue "owner/repo#12"
check "owner/repo#N form reads the same repository" "none" 0

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAIL_LIST=1 bash scripts/follow-up-issue.sh "$PR" 2>/dev/null)
code=$?
check "an API error exits 1" "" 1

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" bash scripts/follow-up-issue.sh not-a-pr 2>/dev/null)
code=$?
check "a bad ref exits 2" "" 2

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" bash scripts/follow-up-issue.sh 2>/dev/null)
code=$?
check "no ref exits 2" "" 2

exit $fail
