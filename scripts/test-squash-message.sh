#!/bin/sh
# Offline checks of scripts/squash-message.sh and the squash path of
# scripts/merge-gated.sh. A stub gh on PATH answers from files in a temp dir.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/pr-handling/scripts"
# has-ci.sh delegates to pr-handling; the fake answers as the 404 workflow stub did.
printf "#!/bin/sh\necho false\n" >"$tmp/pr-handling/scripts/has-ci.sh"
export REIN_PR_HANDLING_DIR="$tmp/pr-handling"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "pr view "*"--json title,number") echo '{"title":"feat: x","number":7}' ;;
  "pr view "*"--json title --jq .title") echo "feat: x" ;;
  "api --paginate --slurp repos/o/r/pulls/7/commits") cat "$FAKE_DIR/commits.json" ;;
  "pr view "*"--json headRefOid"*) echo "$FAKE_SHA" ;;
  "pr view "*"baseRefName"*) echo main ;;
  "repo view "*) echo main ;;
  "api --paginate repos/o/r/pulls/7/files"*) ;;
  "pr merge "*) printf '%s\n' "$@" >"$FAKE_DIR/merge-args"
    for a in "$@"; do
      case $prev in --body-file) cp "$a" "$FAKE_DIR/merge-body" ;; esac
      prev=$a
    done ;;
  "api repos/o/r/pulls/7 "*) echo main ;;
  "api -X GET repos/o/r/contents/.github/workflows"*)
    echo "Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
SHA=1111111111111111111111111111111111111111
PR=https://github.com/o/r/pull/7
H='Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>'
O='Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
# pr COMMITS_JSON: write the commits the stub returns, as REST pages of
# full messages. Each commit is given as a headline and a body.
pr() {
  printf '%s\n' "$1" | jq '[map({commit: {message:
    (.messageHeadline + (if .messageBody != "" then "\n\n" + .messageBody else "" end))}})]' \
    >"$tmp/commits.json"
}
msg() {
  PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_SHA="$SHA" "$@" \
    bash scripts/squash-message.sh "$PR"
}
is() {
  if [ "$out" = "$2" ]; then echo "ok   $1"; else
    echo "FAIL $1"; echo "want:"; echo "$2"; echo "got:"; echo "$out"; fail=1; fi
}

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\n$H\"}]"
out=$(msg env)
is "a Haiku-only trailer is removed" "feat: x (#7)
why"

pr "[{\"messageHeadline\":\"a\",\"messageBody\":\"one\\n\\n$H\"},{\"messageHeadline\":\"b\",\"messageBody\":\"two\\n\\n$O\"},{\"messageHeadline\":\"c\",\"messageBody\":\"three\\n\\n$H\"}]"
out=$(msg env)
is "Haiku and Opus: only Opus stays, once, at the end" "feat: x (#7)
* a

one

* b

two

* c

three

$O"

pr "[{\"messageHeadline\":\"a\",\"messageBody\":\"$O\"},{\"messageHeadline\":\"b\",\"messageBody\":\"$O\"}]"
out=$(msg env)
is "a duplicate trailer is merged" "feat: x (#7)
* a

* b

$O"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"plain body\"}]"
out=$(msg env)
is "no trailers: the body is unchanged" "feat: x (#7)
plain body"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\n$H\"}]"
out=$(msg env PR_MERGE_COAUTHOR="$O")
is "PR_MERGE_COAUTHOR is added after a Haiku line is removed" "feat: x (#7)
why

$O"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\n$H\\n$O\"}]"
out=$(msg env PR_MERGE_COAUTHOR="Co-Authored-By: Other <o@x>")
is "PR_MERGE_COAUTHOR is not added when a Claude line remains" "feat: x (#7)
why

$O"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"plain\"}]"
out=$(msg env PR_MERGE_COAUTHOR="$O")
is "PR_MERGE_COAUTHOR is not added when no Haiku line was removed" "feat: x (#7)
plain"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\nco-authored-by: Claude Haiku 5.5 <n@a.com>\"}]"
out=$(msg env)
is "the key matches in any case" "feat: x (#7)
why"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\nCo-Authored-By:\\tClaude Haiku 5.5 <n@a.com>\"}]"
out=$(msg env)
is "a tab after the key still matches" "feat: x (#7)
why"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"$H\"}]"
out=$(msg env)
is "one commit with only a Haiku trailer has an empty body" "feat: x (#7)"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\nCo-Authored-By: Claude 3.5 Haiku <n@a.com>\\nCo-Authored-By: claude-haiku-4-5 <n@a.com>\"}]"
out=$(msg env)
is "other Haiku name forms are removed" "feat: x (#7)
why"

pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\n$H\\nCo-Authored-By: Claudette Smith <claude@x.com>\"}]"
out=$(msg env PR_MERGE_COAUTHOR="$O")
is "a non-Claude name with claude in it does not block PR_MERGE_COAUTHOR" "feat: x (#7)
why

Co-Authored-By: Claudette Smith <claude@x.com>
$O"

long='feat: a long first line that runs well past the seventy characters GitHub keeps in a headline'
pr "[{\"messageHeadline\":\"a\",\"messageBody\":\"one\"},{\"messageHeadline\":\"$long\",\"messageBody\":\"two\"}]"
out=$(msg env)
is "a long commit headline stays whole" "feat: x (#7)
* a

one

* $long

two"

pages='[[{"commit":{"message":"a"}}],[{"commit":{"message":"b"}}]]'
printf '%s\n' "$pages" >"$tmp/commits.json"
out=$(msg env)
is "commits on every page are read" "feat: x (#7)
* a

* b"

# merge-gated.sh: --subject, --body-file and --match-head-commit are passed.
pr "[{\"messageHeadline\":\"feat: x\",\"messageBody\":\"why\\n\\n$H\"}]"
out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_SHA="$SHA" \
  bash scripts/merge-gated.sh "$PR" "$SHA" --squash 2>&1)
args=$(cat "$tmp/merge-args" 2>/dev/null | tr '\n' ' ')
is "merge-gated.sh merges" "merged"
case $args in
  *"--squash --subject feat: x (#7) --body-file "*"--match-head-commit $SHA "*)
    echo "ok   merge-gated.sh passes subject, body file and head pin" ;;
  *) echo "FAIL merge-gated.sh arguments: $args"; fail=1 ;;
esac
n=$(grep -c '^Merged-By-' "$tmp/merge-body")
if [ "$n" = 5 ] && ! grep -q Haiku "$tmp/merge-body"; then
  echo "ok   the body file has no Haiku line and ends with the five identity lines"
else
  echo "FAIL the body file: $(cat "$tmp/merge-body")"; fail=1
fi
rm -f "$tmp/merge-args"
PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_SHA="$SHA" \
  bash scripts/merge-gated.sh "$PR" "$SHA" --merge >/dev/null 2>&1
out=$(tr '\n' ' ' <"$tmp/merge-args")
case $out in
  "pr merge $PR --merge --subject feat: x (#7) --body-file "*" --match-head-commit $SHA ")
    echo "ok   --merge passes the title and number as subject, and a body file" ;;
  *) echo "FAIL --merge arguments: $out"; fail=1 ;;
esac
out=$(PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" FAKE_SHA=2222222222222222222222222222222222222222 \
  bash scripts/merge-gated.sh "$PR" "$SHA" --squash 2>&1)
case $out in
  "refused: the head moved"*) echo "ok   a moved head is still refused" ;;
  *) echo "FAIL a moved head: $out"; fail=1 ;;
esac
exit $fail
