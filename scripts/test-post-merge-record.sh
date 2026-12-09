#!/usr/bin/env bash
# Check post-merge-record.sh with a fake gh that keeps comments in a file. A post
# that stores the comment and then fails (FAKE_POST=stored-error) must not lead
# to a second post: the retry finds the record first.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/usr/bin/env bash
case "$*" in
  "api user"*) echo "agent-user" ;;
  "pr comment "*)
    echo post >>"$FAKE_GH_POSTS"
    case "${FAKE_POST:-ok}" in
      ok) jq -Rs '{body: ., user: {login: "agent-user"}}' <"$5" >>"$FAKE_GH_COMMENTS" ;;
      stored-error)
        jq -Rs '{body: ., user: {login: "agent-user"}}' <"$5" >>"$FAKE_GH_COMMENTS"
        echo "gh: HTTP 502 Bad Gateway" >&2
        exit 1 ;;
      *) echo "gh: HTTP 500 Server Error" >&2; exit 1 ;;
    esac ;;
  *)
    if [ "${FAKE_READ:-ok}" = fail ]; then
      echo "gh: HTTP 500 Server Error" >&2
      exit 1
    fi
    cat "$FAKE_GH_COMMENTS" ;;
esac
EOF2
chmod +x "$tmp/bin/gh"
PR=https://github.com/owner/repo/pull/1
body=$tmp/body.md
printf '🤖 Merge record\n\n**What**\n- PR: %s\n' "$PR" >"$body"

# run NAME WANT_STATE WANT_POSTS WANT_RECORDS [ENV...]: one run. SEED=1 puts a
# record of the PR on it first. Counts the posts and the records afterwards.
run() {
  name=$1 want_state=$2 want_posts=$3 want_records=$4
  shift 4
  comments=$tmp/comments.jsonl posts=$tmp/posts.log
  : >"$comments" && : >"$posts"
  if [ "${SEED:-}" = 1 ]; then
    jq -cn --arg pr "$PR" \
      '{body: ("🤖 Merge record\n\n- PR: " + $pr), user: {login: "agent-user"}}' >>"$comments"
  fi
  out=$(env PATH="$tmp/bin:$PATH" PR_MERGE_RECHECK_SECONDS=0 FAKE_GH_COMMENTS="$comments" \
    FAKE_GH_POSTS="$posts" "$@" bash scripts/post-merge-record.sh "${REF:-$PR}" "$body" 2>/dev/null)
  got_state=$(jq -r .state <<<"$out" 2>/dev/null)
  got_posts=$(wc -l <"$posts")
  got_records=$(jq -s '[.[] | select(.body | contains("- PR: " + $pr))] | length' \
    --arg pr "$PR" "$comments" 2>/dev/null || echo bad)
  if [ "$got_state" = "$want_state" ] && [ "$got_posts" -eq "$want_posts" ] \
    && [ "$got_records" = "$want_records" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: state $got_state (want $want_state), posts $got_posts (want $want_posts), records $got_records (want $want_records)"
    fail=1
  fi
  # bash 3.2 (macOS) keeps a VAR=x set before a function call: clear them.
  unset SEED REF
}

run "a clean post is posted once" posted 1 1 FAKE_POST=ok
REF=owner/repo#1 run "an owner/repo#N ref posts once, as the URL does" posted 1 1 FAKE_POST=ok
run "a post that stored and then failed is not posted again" recorded 1 1 FAKE_POST=stored-error
SEED=1 run "a record already on the PR is not posted" recorded 0 1 FAKE_POST=ok
run "a post that always fails is tried 4 times and stores nothing" failed 4 0 FAKE_POST=fail
run "an unreadable record is never posted" failed 0 0 FAKE_READ=fail

# Bodies that are not this PR's record, such as a merge-record.sh error text.
good_body=$body
body=$tmp/error.md
echo "merge-record.sh: $PR is not merged" >"$body"
run "an error text is never posted" failed 0 0 FAKE_POST=ok
printf '🤖 Merge record\n\n**What**\n- PR: https://github.com/owner/repo/pull/2\n' >"$body"
run "a record of another PR is never posted" failed 0 0 FAKE_POST=ok
body=$good_body

out=$(bash scripts/post-merge-record.sh not-a-link "$body" 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
