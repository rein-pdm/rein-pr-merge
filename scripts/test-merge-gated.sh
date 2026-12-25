#!/bin/sh
# Offline checks of scripts/merge-gated.sh: the retries of the merge call and
# the merged check after a 5xx. A stub gh on PATH answers from MODE, VIEW_STATE
# and VIEW_HEAD; fake has-ci and squash-message scripts sit beside a copy of
# the merge script, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/scripts"
cp scripts/merge-gated.sh scripts/live-delete.sh scripts/pr-url.sh scripts/merger-identity.sh "$tmp/scripts/"
printf '#!/bin/sh\necho "${HAS_CI:-false}"\n' >"$tmp/scripts/has-ci.sh"
printf 'feat: x (#7)\n\nbody\n\nCo-Authored-By: Ann <ann@example.com>\n' >"$tmp/squash"
printf '#!/bin/sh\ncat "$FAKE_DIR/squash"\n' >"$tmp/scripts/squash-message.sh"
chmod +x "$tmp/scripts"/*.sh
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "pr view "*"state,"*)
    echo x >>"$FAKE_DIR/views"
    [ -z "$VIEW_FAIL" ] || { echo "HTTP 500" >&2; exit 1; }
    echo "${VIEW_STATE:-OPEN} ${VIEW_HEAD:-$SHA}" ;;
  "pr view "*"headRefName"*) echo "${HEAD_REF:-feat/x} ${HEAD_OWNER:-o} ${HEAD_NAME:-r}" ;;
  "pr view "*"baseRefName"*) echo "${BASE:-main}" ;;
  "pr view "*"mergeStateStatus"*) echo "${MERGE_STATE:-BEHIND}" ;;
  "pr view "*"headRefOid"*)
    if [ -e "$FAKE_DIR/synced" ]; then echo "$NEW"; else echo "$SHA"; fi ;;
  "pr view "*"--json title"*)
    [ -z "$TITLE_FAIL" ] || { echo "HTTP 500" >&2; exit 1; }
    echo "${TITLE:-feat: x}" ;;
  "pr view "*) echo "$SHA" ;;
  "repo view "*) echo "${DEFAULT:-main}" ;;
  "pr checks "*) echo "${CHECKS_JSON:-[]}"; exit "${CHECKS_RC:-0}" ;;
  "api user"*) echo o ;;
  "api --paginate "*"/files?"*)
    [ -z "$FILES_FAIL" ] || { echo "HTTP 500" >&2; exit 1; }
    cat "$FAKE_DIR/files" 2>/dev/null; exit 0 ;;
  "api --paginate "*"approve delete"*) echo "$APPROVAL_ID" ;;
  "api --paginate "*) echo "$MARKER_AT" ;;
  "api repos/"*"/commits/"*) echo "${HEAD_AT:-2026-12-05T09:00:00Z}" ;;
  "api -X PUT "*)
    echo "$*" >>"$FAKE_DIR/puts"
    [ -z "$SYNC_FAIL" ] || { echo "HTTP 422" >&2; exit 1; }
    touch "$FAKE_DIR/synced"
    exit 0 ;;
  "pr merge "*)
    echo "$*" >>"$FAKE_DIR/args"
    prev=
    for a in "$@"; do
      case $prev in
        --subject) echo "$a" >"$FAKE_DIR/subject" ;;
        --body-file) cp "$a" "$FAKE_DIR/body" ;;
      esac
      prev=$a
    done
    n=$(($(cat "$FAKE_DIR/calls" 2>/dev/null || echo 0) + 1))
    echo $n >"$FAKE_DIR/calls"
    case "$MODE" in
      flaky) [ $n -eq 1 ] && { echo "HTTP 401: Requires authentication" >&2; exit 1; } ;;
      graphql) [ $n -le 2 ] && { echo "GraphQL: Something went wrong while executing your query. This may be the result of a timeout, or it could be a GitHub bug. (mergePullRequest)" >&2; exit 1; } ;;
      basemoved) [ $n -eq 1 ] && { echo "GraphQL: Base branch was modified. Review and try the merge again. (mergePullRequest)" >&2; exit 1; } ;;
      server) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;;
      mixed)
        if [ $n -eq 1 ]; then echo "HTTP 502: Bad Gateway" >&2
        else echo "X Pull request is already merged (HTTP 405)" >&2; fi
        exit 1 ;;
      refused) echo "X Pull request is not mergeable (HTTP 405)" >&2; exit 1 ;;
    esac
    exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
# The retries wait 2 and 4 seconds; the tests do not.
printf '#!/bin/sh\necho "$1" >>"$FAKE_DIR/sleeps"\n' >"$tmp/bin/sleep"
chmod +x "$tmp/bin/sleep"

SHA=0123456789abcdef0123456789abcdef01234567
OTHER=ffffffffffffffffffffffffffffffffffffffff
NEW=1111111111111111111111111111111111111111
PR=https://github.com/o/r/pull/7
method= # set to --merge or --rebase for one run; empty is the default squash
run() { # run MODE [VAR=value ...]: one merge attempt, its output in out
  mode=$1
  shift
  rm -f "$tmp/sleeps" "$tmp/calls" "$tmp/args" "$tmp/views" "$tmp/puts" "$tmp/synced" "$tmp/subject" "$tmp/body"
  rm -rf "$tmp/t" && mkdir "$tmp/t"
  out=$(env -u CLAUDE_SESSION_ID -u PR_MERGE_SESSION PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" \
    SHA=$SHA NEW=$NEW MODE="$mode" TMPDIR="$tmp/t" "$@" \
    bash "$tmp/scripts/merge-gated.sh" "$PR" "$SHA" $method 2>&1)
}
no_temp() { # no_temp NAME: the script left no temp file behind
  if [ -z "$(ls -A "$tmp/t")" ]; then echo "ok   $1"; else echo "FAIL $1: $(ls -A "$tmp/t")"; fail=1; fi
}
check() { # check NAME WANT_TEXT WANT_CALLS: WANT_TEXT starts the last output line
  last=$(printf '%s\n' "$out" | tail -n 1)
  case $last in
    "$2"*) ;;
    *) echo "FAIL $1: want '$2' as the last line, got: $out"; fail=1; return ;;
  esac
  if [ "$(cat "$tmp/calls" 2>/dev/null || echo 0)" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: $(cat "$tmp/calls") merge calls, want $3"; fail=1
  fi
}

run flaky;   check "a 401 is retried once, then it merges" merged 2
run server;  check "a 502 is tried 3 times, then it is refused" refused 3
if [ "$(tr '\n' ' ' <"$tmp/sleeps")" = "2 4 " ]; then
  echo "ok   the retries wait 2, then 4 seconds"
else
  echo "FAIL the retries wait: $(tr '\n' ' ' <"$tmp/sleeps")"; fail=1
fi
run graphql; check "a GraphQL query error twice, then it merges" merged 3
run basemoved; check "a GraphQL base-moved error is retried, then it merges" merged 2
run refused; check "a GitHub refusal is not retried" refused 1
if [ -e "$tmp/views" ]; then
  echo "FAIL a GitHub refusal reads the PR state"; fail=1
else
  echo "ok   a GitHub refusal reads no PR state"
fi
run server VIEW_STATE=MERGED
check "a 502, then the PR merged at the pinned head, reports merged" merged 3
run server VIEW_STATE=MERGED VIEW_HEAD=$OTHER
check "a 502, then the PR merged at another head, is refused" refused 3
run mixed VIEW_STATE=MERGED
check "a 502, then 405 already merged, with the PR merged at the pin, reports merged" merged 2
run mixed VIEW_STATE=MERGED VIEW_HEAD=$OTHER
check "a 502, then 405 already merged, with the PR merged at another head, is refused" refused 2
run server VIEW_FAIL=1
check "a 502, then the PR cannot be read, is unknown, not refused" unknown 3
pins=$(grep -c -- "--match-head-commit $SHA" "$tmp/args")
if [ "$pins" = 3 ]; then
  echo "ok   the merge and its retries all keep the head pin"
else
  echo "FAIL the head pin is on $pins of 3 merge calls"; fail=1
fi
# The base check: only the default branch takes the merge.
run none BASE=feat/parent
check "a stacked part on another base is refused before any merge" "refused: base feat/parent" 0
run none DEFAULT=develop BASE=develop
check "a PR on the default branch develop merges" merged 1
run none DEFAULT=develop BASE=main
check "a PR on main is refused when develop is the default" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x
check "a promotion PR from this repo into main merges" merged 1
case $out in
  *"promotion: merging release/promote-x into main"*) echo "ok   the promotion line names the head and base" ;;
  *) echo "FAIL the promotion line is missing: $out"; fail=1 ;;
esac
run none DEFAULT=develop BASE=master HEAD_REF=release/promote-x
check "a promotion PR into master merges" merged 1
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x HEAD_OWNER=fork
check "a promotion PR from a fork is refused" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=release/promote-x HEAD_NAME=other
check "a promotion PR from another repo of the same owner is refused" "refused: base main" 0
run none DEFAULT=develop BASE=main HEAD_REF=feature/x
check "a feature head into main is refused" "refused: base main" 0
run none DEFAULT=develop BASE=feat/y HEAD_REF=release/promote-x
check "a promotion head into another base is refused" "refused: base feat/y" 0
run none BASE=feat/y HEAD_REF=feat/part
check "a stacked part with base feat/y is refused" "refused: base feat/y" 0
# A merge refused as not mergeable syncs the branch, then the head must be read again.
run refused NEW=$NEW
check "not mergeable: the branch is synced and the new head is named" "refused: synced with the base; the head is now $NEW" 1
if [ "$(grep -c 'update-branch' "$tmp/puts")" = 1 ]; then
  echo "ok   not mergeable calls the update-branch API once"
else
  echo "FAIL not mergeable does not call update-branch once"; fail=1
fi
run refused NEW=$SHA
check "not mergeable: a sync that leaves the head is refused" "refused: not mergeable at $SHA" 1
run refused SYNC_FAIL=1
check "not mergeable: a failed sync is refused" "refused: not mergeable, and the sync with the base failed" 1
run refused MERGE_STATE=BLOCKED
check "not mergeable and blocked by policy: nothing is synced" "refused: not mergeable (BLOCKED)" 1
if [ -e "$tmp/puts" ]; then echo "FAIL a blocked PR is synced"; fail=1; else echo "ok   a blocked PR gets no update-branch call"; fi
# FidesLayer validation as the only red check: pr-handling's owner-rule marker decides.
RED_VALIDATION='[{"name":"validation","bucket":"fail"}]'
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=2026-12-05T10:00:00Z
check "a red validation check with the owner marker after the head merges" merged 1
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=
check "a red validation check without the owner marker is refused" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=1 CHECKS_JSON="$RED_VALIDATION" MARKER_AT=2026-12-05T08:00:00Z
check "an owner marker older than the head does not count" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=1 MARKER_AT=2026-12-05T10:00:00Z \
  CHECKS_JSON='[{"name":"validation","bucket":"fail"},{"name":"unit","bucket":"fail"}]'
check "a red check other than validation is refused even with the marker" "refused: a check on $SHA" 0
run none HAS_CI=true CHECKS_RC=0 CHECKS_JSON='[{"name":"validation","bucket":"pass"}]'
check "all checks green merges without any marker" merged 1
# Merger identity: a squash commit ends with the five Merged-By trailers.
ID='PR_MERGE_AGENT=pi-1 PR_MERGE_MODEL=qwen-2 PR_MERGE_SESSION=sess-9'
run none $ID
check "a squash merge merges" merged 1
no_temp "a squash merge leaves no temp file"
if [ "$(cat "$tmp/subject")" = "feat: x (#7)" ]; then
  echo "ok   a squash merge passes the title and number as subject"
else
  echo "FAIL a squash subject: $(cat "$tmp/subject")"; fail=1
fi
{ cat "$tmp/subject"; echo; cat "$tmp/body"; } >"$tmp/message"
git interpret-trailers --parse "$tmp/message" >"$tmp/trailers"
if [ "$(grep '^Merged-By-' "$tmp/trailers" | cut -d: -f1 | tr '\n' ' ')" = "Merged-By-Agent Merged-By-Model Merged-By-Session Merged-By-OS Merged-By-Host " ] &&
  grep -qx 'Merged-By-Agent: pi-1' "$tmp/trailers" &&
  grep -qx 'Merged-By-Session: sess-9' "$tmp/trailers"; then
  echo "ok   the five Merged-By keys parse with git interpret-trailers, in order"
else
  echo "FAIL the squash trailers: $(cat "$tmp/trailers")"; fail=1
fi
if grep -qx 'Co-Authored-By: Ann <ann@example.com>' "$tmp/body" &&
  grep -qx 'Co-Authored-By: Ann <ann@example.com>' "$tmp/trailers"; then
  echo "ok   the squash body keeps its Co-Authored-By line, as a trailer"
else
  echo "FAIL the squash Co-Authored-By line is lost or not a trailer: $(cat "$tmp/trailers")"; fail=1
fi
# Merge commit: the subject is the title and number, the body the identity only.
method=--merge
run none $ID TITLE='feat: y'
method=
check "a --merge merge merges" merged 1
no_temp "a --merge merge leaves no temp file"
if [ "$(cat "$tmp/subject")" = "feat: y (#7)" ] && [ "$(wc -l <"$tmp/body" | tr -d ' ')" = 5 ] &&
  [ "$(grep -c '^Merged-By-' "$tmp/body")" = 5 ]; then
  echo "ok   --merge uses the title as subject and the five identity lines as body"
else
  echo "FAIL --merge subject or body: $(cat "$tmp/subject") / $(cat "$tmp/body")"; fail=1
fi
method=--merge
run none TITLE_FAIL=1
method=
check "a --merge whose title cannot be read is unknown, not refused" "unknown: cannot read the PR title" 0
# Rebase keeps the commits: the call is as it was, with no subject or body.
method=--rebase
run none
method=
check "a rebase merge merges" merged 1
no_temp "a rebase merge leaves no temp file"
if grep -qxF "pr merge $PR --rebase --match-head-commit $SHA" "$tmp/args" &&
  ! grep -q -e '--subject' -e '--body-file' "$tmp/args"; then
  echo "ok   a rebase merge passes no subject and no body"
else
  echo "FAIL a rebase merge call: $(cat "$tmp/args")"; fail=1
fi
run refused
no_temp "a refused merge leaves no temp file"
method=--merge
run refused
method=
no_temp "a refused --merge leaves no temp file"
# A body whose last line is prose "Key: value": the identity still parses as trailers.
printf 'feat: x (#7)\n\nWe fixed it here.\nWhy: a reason\n' >"$tmp/squash"
run none $ID
check "a squash merge after a prose last line merges" merged 1
{ cat "$tmp/subject"; echo; cat "$tmp/body"; } >"$tmp/message"
if [ "$(git interpret-trailers --parse "$tmp/message" | grep -c '^Merged-By-')" = 5 ]; then
  echo "ok   the identity after a prose last line parses as five trailers"
else
  echo "FAIL the identity joins the prose paragraph: $(cat "$tmp/body")"; fail=1
fi
# A merge that deletes a live resource needs the owner's approval of this head.
tf() { printf '{"filename":"a.tf","status":"modified","deletions":1,"patch":"%s"}\n' "$1" >"$tmp/files"; }
tf '-resource \"auth0_client\" \"x\" {'
run none
check "a removed resource is refused before any merge" "refused: this merge deletes live resources: auth0_client.x." 0
run none APPROVAL_ID=5
check "the owner's approval of this head merges" merged 1
tf '-module \"db\" {'
run none
check "a removed module is refused" "refused: this merge deletes live resources: module.db." 0
tf '-resource \"a\" \"x\" {\n+resource \"a\" \"y\" {\n+moved {\n+  from = a.x\n+  to = a.y\n+}'
run none
check "a resource renamed with a moved block merges" merged 1
printf '{"filename":"a.tf","status":"removed","deletions":900}\n' >"$tmp/files"
run none
check "a .tf file with no patch text is refused" "refused: GitHub shows no diff for a.tf" 0
run none FILES_FAIL=1
check "a file list that cannot be read is refused" "refused: could not read" 0
exit $fail
