#!/bin/sh
# Offline checks of scripts/pin-readme.sh. A stub gh on PATH answers from FAKE_*
# variables and logs each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "api repos/o/r --jq .default_branch") echo main ;;
  "api repos/o/r/contents/rein.json")
    [ "$FAKE_REIN_JSON" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_REIN_JSON" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo '{}' ;;
  "api repos/o/r/readme")
    [ "$FAKE_README" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_README" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '{"path":"README.md","sha":"r1","content":"%s"}\n' \
      "$(base64 <"$FAKE_README_FILE" | tr -d '\n')" ;;
  "api repos/o/r/contents/README.md?ref=docs/pin-"*)
    [ "$FAKE_BRANCH_README" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    src=$FAKE_BRANCH_README_FILE sha=b1
    [ -f "$LOG.conflicted" ] && { src=$FAKE_RETRY_README_FILE sha=b2; }
    printf '{"path":"README.md","sha":"%s","content":"%s"}\n' "$sha" \
      "$(base64 <"$src" | tr -d '\n')" ;;
  "api -X POST repos/o/r/merges -f base=docs/pin-"*)
    [ "$FAKE_MERGE" = conflict ] && { echo "gh: HTTP 409" >&2; exit 1; }
    [ "$FAKE_MERGE" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo '{}' ;;
  "api --paginate repos/o/r/pulls?state=open"*)
    # The open PRs whose head is docs/pin-*, as the script's jq filter leaves them.
    [ -n "$FAKE_OPEN_PR" ] && printf '%s\n' "$FAKE_OPEN_PR"
    exit 0 ;;
  "api repos/o/r/pulls?state=all&head=o:docs/pin-"*)
    [ -n "$FAKE_PR_STATE" ] && printf '%s\t%s\t%s\n' "$FAKE_PR_STATE" "${FAKE_PR_MERGED:--}" "$FAKE_PR_URL"
    exit 0 ;;
  "api repos/o/r/git/ref/heads/docs/pin-"*)
    [ "$FAKE_BRANCH" = exists ] && { echo '{}'; exit 0; }
    [ "$FAKE_BRANCH" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  "api repos/o/r/pulls/77 --jq .body")
    if [ -n "$FAKE_PR_BODY" ]; then printf '%s\n' "$FAKE_PR_BODY"; exit 0; fi
    printf '## Why\n\nThe release step made v0.1.0. The README install line still names v0.1.0.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n' ;;
  "api -X PATCH repos/o/r/pulls/77 "*) echo '{}' ;;
  "api repos/o/r/pulls/"*" --jq .state") echo "${FAKE_STALE_STATE:-open}" ;;
  "api -X POST repos/o/r/issues/"*"/comments "*)
    [ "$FAKE_COMMENT" = fail ] && { echo "gh: HTTP 403" >&2; exit 1; }
    echo '{}' ;;
  "pr close https://github.com/o/r/pull/"*)
    [ "$FAKE_CLOSE" = fail ] && { echo "gh: HTTP 403: Resource not accessible" >&2; exit 1; }
    echo '' ;;
  "api repos/o/r/git/ref/heads/main --jq .object.sha") echo "$FAKE_HEAD" ;;
  "api -X DELETE repos/o/r/git/refs/heads/docs/pin-"*) echo '{}' ;;
  "api -X POST repos/o/r/git/refs "*)
    [ "$FAKE_REF" = fail ] && { echo "gh: Reference already exists (HTTP 422)" >&2; exit 1; }
    echo '{}' ;;
  "api -X PUT repos/o/r/contents/README.md --input "*)
    if [ "$FAKE_PUT" = conflict_once ] && [ ! -f "$LOG.conflicted" ]; then
      : >"$LOG.conflicted"; echo "gh: HTTP 409" >&2; exit 1
    fi
    [ "$FAKE_PUT" = fail ] && { echo "gh: HTTP 409" >&2; exit 1; }
    cp "$6" "$LOG.put"
    sed -n 's/.*"content":"\([^"]*\)".*/\1/p' "$6" | base64 -d >"$LOG.readme"
    grep -o '"branch":"[^"]*"' "$6" >"$LOG.branch"
    echo '{}' ;;
  "api -X POST repos/o/r/pulls --input "*)
    [ "$FAKE_PR" = fail ] && { echo "gh: HTTP 422" >&2; exit 1; }
    cp "$6" "$LOG.pr"
    echo "https://github.com/o/r/pull/91" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# README.md of the default branch: one pin in backticks, or a pin of another
# repo, or no pin line.
printf '# r\n\nInstall: `rein install -g github:o/r#v0.1.0`\n\nUse it.\n' >"$tmp/old.md"
printf '# r\n\nInstall: `rein install -g github:o/r#v0.2.0`\n' >"$tmp/same.md"
printf '# r\n\nInstall: `rein install -g github:x/y#v0.1.0`\n' >"$tmp/other.md"
printf '# r\n\nNo install line here.\n' >"$tmp/none.md"
sed 's/#v0.1.0/#v0.2.0/' "$tmp/old.md" >"$tmp/expected.md"
# A tag followed by a comma, and a repo part in other case.
printf '# r\n\nInstall: rein install -g github:o/r#v0.1.0, then use it.\n' >"$tmp/comma.md"
# The README read again after a 409: its text changed after the first read.
printf '# r\n\nChanged after the first read.\n\nInstall: `rein install -g github:o/r#v0.1.0`\n\nUse it.\n' >"$tmp/changed.md"
sed 's/#v0.1.0/#v0.2.0/' "$tmp/changed.md" >"$tmp/changed-expected.md"
printf '# r\n\nInstall: rein install -g github:O/R#v0.1.0\n' >"$tmp/upper.md"
printf '# r\n\nInstall: `rein install -g github:o/r#v0.3.0`\n' >"$tmp/newer.md"
# The install line of issue 548: the quoted name and the git+https URL.
printf '# r\n\nInstall: rein install -g "pr-handling@git+https://github.com/O/R.git#v0.1.0"\n' >"$tmp/gitform.md"

URL=https://github.com/o/r/pull/7

# check <name> <text the output must hold> <exit code> <pr> <tag> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 pr=$4 tag=$5
  shift 5
  : >"$tmp/log"
  rm -f "$tmp/log.readme" "$tmp/log.branch" "$tmp/log.pr" "$tmp/log.put" \
    "$tmp/log.conflicted"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_README=ok \
    FAKE_README_FILE="$tmp/old.md" FAKE_BRANCH=absent FAKE_HEAD=abc123 \
    FAKE_REF=ok FAKE_PUT=ok FAKE_PR=ok FAKE_REIN_JSON=ok FAKE_PR_STATE= \
    FAKE_PR_URL= FAKE_PR_MERGED= FAKE_MERGE=ok FAKE_OPEN_PR= \
    FAKE_RETRY_README_FILE="$tmp/old.md" \
    FAKE_BRANCH_README=ok FAKE_BRANCH_README_FILE="$tmp/old.md" \
    "$@" bash scripts/pin-readme.sh "$pr" "$tag" 2>&1)
  code=$?
  case $out in
    *"$want"*) hit=yes ;;
    *) hit=no ;;
  esac
  if [ "$hit" = yes ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got exit $code: $out"
    fail=1
  fi
}

# no_write <name>: the last run made no POST and no PUT.
no_write() {
  if grep -q -e '-X POST' -e '-X PUT' -e '-X PATCH' "$tmp/log"; then
    echo "FAIL $1: a write call was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# no_put <name>: the last run made no PUT.
no_put() {
  if grep -q -e '-X PUT' "$tmp/log"; then
    echo "FAIL $1: a PUT was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# no_put <name>: the last run made no PUT.
no_put() {
  if grep -q -e '-X PUT' "$tmp/log"; then
    echo "FAIL $1: a PUT was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# logged <name> <fixed text>: the last run made a call with that text.
logged() {
  if grep -q -F -- "$2" "$tmp/log"; then
    echo "ok   $1"
  else
    echo "FAIL $1: no call with '$2'"; fail=1
  fi
}

check "a missing tag is a usage error" 'usage: pin-readme.sh' 2 "$URL" ""
check "a tag without v is a usage error" 'usage: pin-readme.sh' 2 "$URL" "0.2.0"
check "a bad PR is a usage error" 'usage: pin-readme.sh' 2 not-a-pr v0.2.0
check "owner/repo#N is read as the PR" 'opened https://github.com/o/r/pull/91' 0 \
  o/r#7 v0.2.0
check "a repo with no rein.json is not a rein program" \
  'skipped: not a rein program' 0 "$URL" v0.2.0 FAKE_REIN_JSON=missing
no_write "a repo with no rein.json makes no write"
check "a rein.json read error fails" 'failed: read rein.json' 0 "$URL" v0.2.0 \
  FAKE_REIN_JSON=error
no_write "a failed rein.json read makes no write"
check "a README with no pin line is skipped" 'skipped: no pin' 0 "$URL" v0.2.0 \
  FAKE_README_FILE="$tmp/none.md"
no_write "a README with no pin makes no write"
check "a pin of another repo is not this repo's pin" 'skipped: no pin' 0 "$URL" \
  v0.2.0 FAKE_README_FILE="$tmp/other.md"
check "a repo with no README is skipped" 'skipped: no pin' 0 "$URL" v0.2.0 \
  FAKE_README=missing
check "a README read error fails" 'failed: read README' 0 "$URL" v0.2.0 \
  FAKE_README=error
no_write "a failed README read makes no write"
check "a pin already at the tag is skipped" 'skipped: pin already v0.2.0' 0 "$URL" \
  v0.2.0 FAKE_README_FILE="$tmp/same.md"
no_write "a pin already at the tag makes no write"
OPEN_OLD=$(printf 'docs/pin-v0.1.0\thttps://github.com/o/r/pull/77')
OPEN_SAME=$(printf 'docs/pin-v0.2.0\thttps://github.com/o/r/pull/77')
check "an open pin PR whose branch has the tag is skipped" \
  'skipped: pin PR open https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_SAME" FAKE_BRANCH=exists FAKE_BRANCH_README_FILE="$tmp/same.md"
no_write "an open pin PR whose branch has the tag makes no write"
check "an open pin PR for an older tag is updated, not duplicated" \
  'updated https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_OLD"
logged "the open PR's README is read on its branch" \
  'repos/o/r/contents/README.md?ref=docs/pin-v0.1.0'
if [ ! -f "$tmp/log.pr" ] && ! grep -q -- '-X POST repos/o/r/git/refs' "$tmp/log"; then
  echo "ok   the update opens no PR and makes no branch"
else
  echo "FAIL the update opens no PR and makes no branch"; fail=1
fi
if grep -q '"branch":"docs/pin-v0.1.0"' "$tmp/log.branch" &&
  cmp -s "$tmp/log.readme" "$tmp/expected.md"; then
  echo "ok   the pin moves on the open PR's branch"
else
  echo "FAIL the pin moves on the open PR's branch"; fail=1
fi
logged "the open PR is retitled to the new tag" \
  '-X PATCH repos/o/r/pulls/77 -f title=docs(readme): pin the install to v0.2.0'
logged "the open PR's body names the new tag" 'The release step made v0.2.0.'
# A second update: the branch name still says v0.1.0, but its pin is v0.1.5.
# The body must name the new tag, so the old tag comes from the branch pin.
sed 's/v0\.1\.0/v0.1.5/g' "$tmp/old.md" > "$tmp/second.md"
second_body='## Why

The release step made v0.1.5. The README install line still names v0.1.5.

🤖 Generated with [Claude Code](https://claude.com/claude-code)'
check "a second update of an open pin PR takes its body tag from the branch pin" \
  'updated https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_OLD" \
  FAKE_BRANCH_README_FILE="$tmp/second.md" FAKE_PR_BODY="$second_body"
logged "the second update names the new tag in the body" 'The release step made v0.2.0.'
logged "the second update keeps its footer" 'Generated with [Claude Code]'
logged "the open PR's body keeps its footer" 'Generated with [Claude Code]'
OPEN_NEW=$(printf 'docs/pin-v0.3.0\thttps://github.com/o/r/pull/77')
check "an open pin PR for a newer tag is skipped, not downgraded" \
  'skipped: pin PR open https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_NEW" FAKE_BRANCH_README_FILE="$tmp/newer.md"
no_write "an open pin PR for a newer tag makes no write"
check "an open pin PR whose branch conflicts with the default branch is superseded" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_OLD" \
  FAKE_MERGE=conflict
if grep -q '"branch":"docs/pin-v0.2.0"' "$tmp/log.branch" &&
  ! grep -q 'docs/pin-v0.1.0' "$tmp/log.branch"; then
  echo "ok   the pin commit goes to the new branch only, not the stale one"
else
  echo "FAIL the pin commit went to the stale branch: $(cat "$tmp/log.branch")"; fail=1
fi
logged "the superseded PR's state is read before it is closed" \
  'repos/o/r/pulls/77 --jq .state'
logged "the superseded PR gets a comment that names the new PR" \
  'Superseded by https://github.com/o/r/pull/91.'
logged "the superseded PR is closed" 'pr close https://github.com/o/r/pull/77'
open_at=$(grep -n -F -- 'pulls --input' "$tmp/log" | cut -d: -f1)
note_at=$(grep -n -F -- 'Superseded by' "$tmp/log" | cut -d: -f1)
close_at=$(grep -n -F -- 'pr close' "$tmp/log" | cut -d: -f1)
if [ -n "$open_at" ] && [ "$open_at" -lt "$note_at" ] && [ "$note_at" -lt "$close_at" ]; then
  echo "ok   the new PR opens, then the comment, then the close"
else
  echo "FAIL the new PR opens, then the comment, then the close"; fail=1
fi
check "a stale conflicting pin PR whose close fails reports it and opens no second PR" \
  'failed: close stale pin PR https://github.com/o/r/pull/77: gh: HTTP 403' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_OLD" FAKE_MERGE=conflict FAKE_CLOSE=fail
case $out in
  *"(new pin PR https://github.com/o/r/pull/91)"*) echo "ok   a failed close names the new pin PR" ;;
  *) echo "FAIL a failed close names the new pin PR: $out"; fail=1 ;;
esac
if [ "$(grep -c -F -- 'pulls --input' "$tmp/log")" = 1 ]; then
  echo "ok   a failed close opens one PR only"
else
  echo "FAIL a failed close opens one PR only"; fail=1
fi
check "a stale conflicting pin PR whose comment fails is not closed" \
  'failed: comment on stale pin PR https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_OLD" FAKE_MERGE=conflict FAKE_COMMENT=fail
if grep -q -F -- 'pr close' "$tmp/log"; then
  echo "FAIL a failed comment is followed by no close"; fail=1
else
  echo "ok   a failed comment is followed by no close"
fi
check "a stale pin PR whose merge fails with a non-conflict error fails, not superseded" \
  'failed: merge main into docs/pin-v0.1.0' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_OLD" \
  FAKE_MERGE=error
if grep -q -F -- 'pulls --input' "$tmp/log" || grep -q -F -- 'pr close' "$tmp/log"; then
  echo "FAIL a non-conflict merge error opened or closed a PR"; fail=1
else
  echo "ok   a non-conflict merge error opens and closes nothing"
fi
check "a stale conflicting pin PR that is no longer open is not closed" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_OLD" \
  FAKE_MERGE=conflict FAKE_STALE_STATE=closed
if grep -q -F -- 'pr close' "$tmp/log" || grep -q -F -- 'Superseded by' "$tmp/log"; then
  echo "FAIL a PR that is not open gets no comment and no close"; fail=1
else
  echo "ok   a PR that is not open gets no comment and no close"
fi
# Two open pin PRs: an earlier supersede failed to close the older one. The
# newest by branch tag is used, and the older one is closed on this run.
OPEN_TWO=$(printf 'docs/pin-v0.1.0\thttps://github.com/o/r/pull/78\ndocs/pin-v0.2.0\thttps://github.com/o/r/pull/91')
check "with two open pin PRs the newest is kept and skipped" \
  'skipped: pin PR open https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_TWO" FAKE_BRANCH_README_FILE="$tmp/same.md"
logged "the older open pin PR gets a comment that names the newest" \
  '-X POST repos/o/r/issues/78/comments -f body=🤖 Superseded by https://github.com/o/r/pull/91.'
logged "the older open pin PR is closed" 'pr close https://github.com/o/r/pull/78'
if grep -q -F -- 'pr close https://github.com/o/r/pull/91' "$tmp/log"; then
  echo "FAIL the newest open pin PR is not closed"; fail=1
else
  echo "ok   the newest open pin PR is not closed"
fi
OPEN_TWO_OLD=$(printf 'docs/pin-v0.1.0\thttps://github.com/o/r/pull/78\ndocs/pin-v0.1.5\thttps://github.com/o/r/pull/77')
check "with two open pin PRs the newest takes the pin in place" \
  'updated https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 FAKE_OPEN_PR="$OPEN_TWO_OLD"
logged "the older open pin PR is closed after the update" 'pr close https://github.com/o/r/pull/78'
check "with two open pin PRs a failed close of the older one is reported" \
  'failed: close stale pin PR https://github.com/o/r/pull/78: gh: HTTP 403' 0 "$URL" v0.2.0 \
  FAKE_OPEN_PR="$OPEN_TWO" FAKE_BRANCH_README_FILE="$tmp/same.md" FAKE_CLOSE=fail
check "with no open pin PR the pin is opened as a PR" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_OPEN_PR=
logged "the open pin PR list is read" 'api --paginate repos/o/r/pulls?state=open'
check "an existing pin branch with a closed PR is skipped" \
  'skipped: pin PR closed https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 \
  FAKE_BRANCH=exists FAKE_PR_STATE=closed FAKE_PR_URL=https://github.com/o/r/pull/77
no_write "an existing pin branch with a closed PR makes no write"
logged "the PR list covers every state" \
  'repos/o/r/pulls?state=all&head=o:docs/pin-v0.2.0'
check "an existing pin branch with a merged PR is skipped" \
  'skipped: pin PR merged https://github.com/o/r/pull/77' 0 "$URL" v0.2.0 \
  FAKE_BRANCH=exists FAKE_PR_STATE=closed FAKE_PR_MERGED=2026-12-01T10:00:00Z \
  FAKE_PR_URL=https://github.com/o/r/pull/77
no_write "an existing pin branch with a merged PR makes no write"
check "an existing pin branch with the tag in its README gets its PR" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_BRANCH=exists \
  FAKE_BRANCH_README_FILE="$tmp/same.md"
if grep -q -e '-X POST repos/o/r/git/refs' -e '-X PUT' "$tmp/log"; then
  echo "FAIL an existing pin branch with the tag is not committed again"; fail=1
else
  echo "ok   an existing pin branch with the tag is not committed again"
fi
if grep -q '"head":"docs/pin-v0.2.0"' "$tmp/log.pr"; then
  echo "ok   the PR is opened from the existing branch"
else
  echo "FAIL the PR is opened from the existing branch"; fail=1
fi
check "an existing pin branch without the tag gets the pin and its PR" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_BRANCH=exists
if grep -q -- '-X POST repos/o/r/git/refs' "$tmp/log"; then
  echo "FAIL an existing pin branch is not made again"; fail=1
else
  echo "ok   an existing pin branch is not made again"
fi
if grep -q '"sha":"b1"' "$tmp/log.put"; then
  echo "ok   the pin commit uses the sha of the branch README"
else
  echo "FAIL the pin commit uses the sha of the branch README"; fail=1
fi
if cmp -s "$tmp/log.readme" "$tmp/expected.md"; then
  echo "ok   the pin commit moves only the pin on the branch"
else
  echo "FAIL the pin commit moves only the pin on the branch"; fail=1
fi
if grep -q '"head":"docs/pin-v0.2.0"' "$tmp/log.pr"; then
  echo "ok   the PR is opened from the branch with the pin"
else
  echo "FAIL the PR is opened from the branch with the pin"; fail=1
fi
check "a README conflict reads the README again and opens the PR" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_PUT=conflict_once \
  FAKE_RETRY_README_FILE="$tmp/changed.md"
if [ "$(grep -c -e '-X PUT' "$tmp/log")" = 2 ]; then
  echo "ok   a README conflict is retried once"
else
  echo "FAIL a README conflict is retried once"; fail=1
fi
logged "the README is read again on the pin branch" \
  'repos/o/r/contents/README.md?ref=docs/pin-v0.2.0'
if grep -q '"sha":"b2"' "$tmp/log.put"; then
  echo "ok   the retried pin commit uses the sha of the fresh read"
else
  echo "FAIL the retried pin commit uses the sha of the fresh read"; fail=1
fi
if cmp -s "$tmp/log.readme" "$tmp/changed-expected.md"; then
  echo "ok   the retried pin commit moves only the pin of the fresh read"
else
  echo "FAIL the retried pin commit moves only the pin of the fresh read"; fail=1
fi
check "a README conflict whose fresh read has no pin fails" \
  'failed: commit README.md: no pin in README.md on docs/pin-v0.2.0' 0 "$URL" \
  v0.2.0 FAKE_PUT=conflict_once FAKE_RETRY_README_FILE="$tmp/none.md"
check "a reused pin branch takes the default branch in first" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_BRANCH=exists
logged "the default branch is merged into the reused pin branch" \
  '-X POST repos/o/r/merges -f base=docs/pin-v0.2.0 -f head=main'
m=$(grep -n -e '-X POST repos/o/r/merges' "$tmp/log" | cut -d: -f1)
p=$(grep -n -e '-X PUT' "$tmp/log" | cut -d: -f1)
if [ -n "$m" ] && [ -n "$p" ] && [ "$m" -lt "$p" ]; then
  echo "ok   the merge comes before the pin commit"
else
  echo "FAIL the merge comes before the pin commit"; fail=1
fi
# A stale reused pin branch (no PR) that conflicts with the default branch is reset.
check "a stale reused pin branch that conflicts with the default branch is reset" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_BRANCH=exists \
  FAKE_MERGE=conflict
logged "the stale pin branch is deleted" '-X DELETE repos/o/r/git/refs/heads/docs/pin-v0.2.0'
logged "the reset pin branch is made from the default branch" '-X POST repos/o/r/git/refs'
logged "the pin is committed on the reset branch" '-X PUT repos/o/r/contents/README.md'
check "a failed merge into a reused pin branch fails" \
  'failed: merge main into docs/pin-v0.2.0' 0 "$URL" v0.2.0 FAKE_BRANCH=exists \
  FAKE_MERGE=error
no_put "a failed merge gets no pin commit"
check "a branch README read error fails" \
  'failed: read README.md on docs/pin-v0.2.0' 0 "$URL" v0.2.0 FAKE_BRANCH=exists \
  FAKE_BRANCH_README=error
no_put "a failed branch README read makes no pin commit"
check "a branch README with no pin fails" 'failed: no pin in README.md' 0 "$URL" \
  v0.2.0 FAKE_BRANCH=exists FAKE_BRANCH_README_FILE="$tmp/none.md"
no_put "a branch README with no pin makes no pin commit"
check "a failed pin commit on an existing branch keeps the branch" \
  'failed: commit README.md' 0 "$URL" v0.2.0 FAKE_BRANCH=exists FAKE_PUT=fail
if grep -q -- '-X DELETE' "$tmp/log"; then
  echo "FAIL a failed pin commit on an existing branch deletes nothing"; fail=1
else
  echo "ok   a failed pin commit on an existing branch deletes nothing"
fi
check "a branch read error fails" 'failed: read branch docs/pin-v0.2.0' 0 "$URL" \
  v0.2.0 FAKE_BRANCH=error
no_write "a failed branch read makes no write"
check "a failed branch create fails" 'failed: create docs/pin-v0.2.0' 0 "$URL" \
  v0.2.0 FAKE_REF=fail
check "a failed README commit fails" 'failed: commit README.md' 0 "$URL" v0.2.0 \
  FAKE_PUT=fail
logged "a failed README commit deletes the branch it made" \
  '-X DELETE repos/o/r/git/refs/heads/docs/pin-v0.2.0'
if [ "$(grep -c -e '-X PUT' "$tmp/log")" = 2 ]; then
  echo "ok   a README conflict twice makes no third PUT"
else
  echo "FAIL a README conflict twice makes no third PUT"; fail=1
fi
check "a failed PR open fails" 'failed: open PR' 0 "$URL" v0.2.0 FAKE_PR=fail
if grep -q -- '-X DELETE' "$tmp/log"; then
  echo "FAIL a failed PR open keeps its branch"; fail=1
else
  echo "ok   a failed PR open keeps its branch"
fi

check "a pin followed by a comma moves its tag only" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/comma.md"
if grep -q -F 'github:o/r#v0.2.0, then' "$tmp/log.readme"; then
  echo "ok   the tag stops before the comma"
else
  echo "FAIL the tag stops before the comma"; fail=1
fi
check "a pin with the repo part in other case is moved" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/upper.md"
if grep -q -F 'github:O/R#v0.2.0' "$tmp/log.readme"; then
  echo "ok   the repo part matches in any case"
else
  echo "FAIL the repo part matches in any case"; fail=1
fi
printf '# r\n\nInstall: rein install -g "github:o/r#v0.1.0"\n' >"$tmp/quoted.md"
check "a quoted github pin is moved" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/quoted.md"
if grep -q -F '"github:o/r#v0.2.0"' "$tmp/log.readme"; then
  echo "ok   the quoted github pin names the new tag"
else
  echo "FAIL the quoted github pin names the new tag"; fail=1
fi
check "a git+https pin is moved" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/gitform.md"
if grep -q -F 'pr-handling@git+https://github.com/O/R.git#v0.2.0"' "$tmp/log.readme"; then
  echo "ok   the git+https pin names the new tag"
else
  echo "FAIL the git+https pin names the new tag"; fail=1
fi
check "a pin is opened as a PR" 'opened https://github.com/o/r/pull/91' 0 "$URL" \
  v0.2.0
logged "the branch is made from the default head" \
  '-X POST repos/o/r/git/refs -f ref=refs/heads/docs/pin-v0.2.0 -f sha=abc123'
logged "the PR is opened" 'repos/o/r/pulls --input'
if cmp -s "$tmp/log.readme" "$tmp/expected.md"; then
  echo "ok   only the pin line changes in README.md"
else
  echo "FAIL only the pin line changes in README.md"; fail=1
fi
if grep -q '"branch":"docs/pin-v0.2.0"' "$tmp/log.branch"; then
  echo "ok   the commit goes on the pin branch"
else
  echo "FAIL the commit goes on the pin branch"; fail=1
fi
if grep -q '"title":"docs(readme): pin the install to v0.2.0"' "$tmp/log.pr" &&
  grep -q '## Why' "$tmp/log.pr" &&
  grep -q 'Generated with \[Claude Code\]' "$tmp/log.pr"; then
  echo "ok   the PR has its title, a Why section and the footer"
else
  echo "FAIL the PR has its title, a Why section and the footer"; fail=1
fi
# A cargo install pin (the rein-lang/rein README shape) moves with the tag. A repo
# with no rein.json (not a Rein program) keeps only this pin.
printf '# r\n\n```sh\ncargo install --git https://github.com/o/r --tag v0.1.0 --locked r\n```\n' >"$tmp/cargo.md"
printf '# r\n\n```sh\ncargo install --tag v0.1.0 --git https://github.com/o/r.git --locked r\n```\n' >"$tmp/cargo-order.md"
printf '# r\n\n```sh\ncargo install --git https://github.com/x/y --tag v0.1.0 --locked y\n```\n' >"$tmp/cargo-other.md"
printf '# r\n\n```sh\ncargo install --git https://github.com/o/r --tag v0.2.0 --locked r\n```\n' >"$tmp/cargo-same.md"
sed 's/--tag v0.1.0/--tag v0.2.0/' "$tmp/cargo.md" >"$tmp/cargo-expected.md"
check "a cargo install pin of this repo is opened as a PR" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/cargo.md"
if cmp -s "$tmp/log.readme" "$tmp/cargo-expected.md"; then
  echo "ok   only the cargo install tag changes in README.md"
else
  echo "FAIL only the cargo install tag changes in README.md"; fail=1
fi
check "a cargo install pin with --tag before --git is moved" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_README_FILE="$tmp/cargo-order.md"
if grep -q -F -- '--tag v0.2.0 --git https://github.com/o/r.git' "$tmp/log.readme"; then
  echo "ok   the cargo pin is moved in either flag order"
else
  echo "FAIL the cargo pin is moved in either flag order"; fail=1
fi
check "a repo with no rein.json keeps its cargo pin moved" \
  'opened https://github.com/o/r/pull/91' 0 "$URL" v0.2.0 FAKE_REIN_JSON=missing \
  FAKE_README_FILE="$tmp/cargo.md"
if cmp -s "$tmp/log.readme" "$tmp/cargo-expected.md"; then
  echo "ok   a repo with no rein.json has its cargo pin moved"
else
  echo "FAIL a repo with no rein.json has its cargo pin moved"; fail=1
fi
check "a cargo pin already at the tag is skipped" 'skipped: pin already v0.2.0' 0 \
  "$URL" v0.2.0 FAKE_REIN_JSON=missing FAKE_README_FILE="$tmp/cargo-same.md"
no_write "a cargo pin already at the tag makes no write"
check "a cargo pin of another repo is not this repo's pin" 'skipped: no pin' 0 \
  "$URL" v0.2.0 FAKE_README_FILE="$tmp/cargo-other.md"
no_write "a cargo pin of another repo makes no write"
check "a repo with no rein.json and no pin is not a rein program" \
  'skipped: not a rein program' 0 "$URL" v0.2.0 FAKE_REIN_JSON=missing \
  FAKE_README_FILE="$tmp/none.md"
no_write "a repo with no rein.json and no pin makes no write"

if grep -q 'package.json' "$tmp/log"; then
  echo "FAIL package.json is never read or written"; fail=1
else
  echo "ok   package.json is never read or written"
fi

if [ "$fail" = 0 ]; then
  echo "all pin checks passed"
else
  echo "pin checks failed"
fi
exit "$fail"
