#!/bin/sh
# Offline checks of scripts/follow-up-issue.sh and scripts/link-comment.sh.
# A stub gh on PATH answers from JSON files in a temp dir, so no GitHub call
# is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "issue list "*) [ -z "$FAIL_LIST" ] || { echo "HTTP 500" >&2; exit 1; }; cat "$FAKE_DIR/issues.json" ;;
  "api user"*) [ -z "$FAIL_USER" ] || { echo "HTTP 500" >&2; exit 1; }; echo me ;;
  "api --paginate "*) [ -z "$FAIL_COMMENTS" ] || { echo "HTTP 500" >&2; exit 1; }; cat "$FAKE_DIR/comments.json" ;;
  "api repos/o/.centy"|"api repos/owner/.centy") echo "gh: Not Found (HTTP ${CENTY_HTTP:-404})" >&2; exit 1 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
# A fake issue-creation: the org keeps its issues in Centy when FAKE_CENTY is set.
mkdir -p "$tmp/ic/scripts"
cat >"$tmp/ic/scripts/issue.sh" <<'STUB'
#!/bin/sh
case "$1" in
  centy) [ -n "$FAKE_CENTY" ] ;;
  list) [ -z "$FAIL_CENTY_LIST" ] || { echo "boom" >&2; exit 1; }; cat "$FAKE_DIR/centy.json" ;;
  *) exit 2 ;;
esac
STUB
REIN_ISSUE_CREATION="$tmp/ic"
export REIN_ISSUE_CREATION

PR=https://github.com/o/r/pull/12
# find_issue <pr-ref>: run follow-up-issue.sh with the stub gh. Sets out and code.
find_issue() {
  out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" bash scripts/follow-up-issue.sh "$1" 2>/dev/null)
  code=$?
}
# link <pr-ref> <issue-url>: run link-comment.sh with the stub gh. Sets out and code.
link() {
  out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" bash scripts/link-comment.sh "$1" "$2" 2>/dev/null)
  code=$?
}
check() {
  if [ "$out" = "$2" ] && [ "$code" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want '$2' exit $3, got '$out' exit $code"; fail=1
  fi
}

# A Centy org: the follow-up issue is found in Centy, not GitHub.
printf '%s\n' '[{"url":"https://github.com/o/.centy/issues/4","title":"Review follow-ups for #12","body":""}]' >"$tmp/centy.json"
printf '%s\n' '[]' >"$tmp/issues.json"
out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_CENTY=1 bash scripts/follow-up-issue.sh "$PR" 2>/dev/null)
code=$?
check "a Centy org finds its follow-up issue in Centy" "existing https://github.com/o/.centy/issues/4" 0

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" CENTY_HTTP=500 bash scripts/follow-up-issue.sh "$PR" 2>/dev/null)
code=$?
check "a failed Centy check exits 1, it does not read GitHub" "" 1

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_CENTY=1 FAIL_CENTY_LIST=1 CLAUDE_CODE_SESSION_ID=rc \
  bash scripts/follow-up-issue.sh "$PR" 2>&1)
code=$?
check "a failed Centy list says so" "follow-up-issue: cannot list Centy issues of o/r: boom Run code: rc" 1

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

# link-comment.sh: a 🤖 comment of the login that links the issue is present.
ISSUE=https://github.com/o/r/issues/7
cat >"$tmp/comments.json" <<'JSON'
[{"user":{"login":"me"},"body":"🤖 Tracked in https://github.com/o/r/issues/7"}]
JSON
link "$PR" "$ISSUE"
check "a 🤖 comment of the login that links the issue is present" "present" 0

printf '%s\n' '[{"user":{"login":"me"},"body":"Tracked in https://github.com/o/r/issues/7"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a comment without 🤖 at its start is absent" "absent" 0

printf '%s\n' '[{"user":{"login":"alice"},"body":"🤖 Tracked in https://github.com/o/r/issues/7"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "another author's 🤖 comment does not count" "absent" 0

printf '%s\n' '[{"user":{"login":"me"},"body":"🤖 Tracked in https://github.com/o/r/issues/70"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a link to issue 70 does not count for issue 7" "absent" 0

printf '%s\n' '[{"user":{"login":"me"},"body":"🤖 Tracked in #7."}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a short #7 reference counts" "present" 0

printf '%s\n' '[{"user":{"login":"me"},"body":"🤖 Tracked in #70"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a short #70 reference does not count for issue 7" "absent" 0

printf '%s\n' '[{"user":{"login":"me"},"body":"🤖 Review done, see #7 for context"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a short #7 in an unrelated 🤖 comment does not count" "absent" 0

printf '%s\n' '[{"user":{"login":"me"},"body":null},{"user":{"login":"me"},"body":"🤖 tracked in #7"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a null comment body is skipped, not an error" "present" 0

printf '%s\n' '[]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "no comment is absent" "absent" 0

# A comment on two pages is read whole: the link is on the second page.
printf '%s\n' '[{"user":{"login":"bob"},"body":"x"}][{"user":{"login":"me"},"body":"🤖 see https://github.com/o/r/issues/7"}]' >"$tmp/comments.json"
link "$PR" "$ISSUE"
check "a link on a later page counts" "present" 0

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAIL_COMMENTS=1 bash scripts/link-comment.sh "$PR" "$ISSUE" 2>/dev/null)
code=$?
check "an API error on the comments exits 1" "" 1

out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAIL_USER=1 bash scripts/link-comment.sh "$PR" "$ISSUE" 2>/dev/null)
code=$?
check "an API error on the login exits 1" "" 1

link "$PR" "https://github.com/o/r/pull/7"
check "a link that is not an issue exits 2" "" 2

link "$PR" "https://github.com/o/r/issues/abc"
check "an issue link with no number exits 2" "" 2

link "not-a-pr" "$ISSUE"
check "a bad PR ref exits 2" "" 2

exit $fail
