#!/bin/sh
# Offline checks of scripts/merge-record.sh. A stub gh on PATH answers from
# JSON files in a temp dir, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  "pr view "*) cat "$FAKE_DIR/pr.json" ;;
  "repo view "*) echo "${VISIBILITY:-PRIVATE}" ;;
  "api user"*) [ -z "$FAIL_USER" ] || { echo "HTTP 500" >&2; exit 1; }; echo Me ;;
  *"/reviews") [ -z "$FAIL_REVIEWS" ] || { echo "HTTP 500" >&2; exit 1; }; cat "$FAKE_DIR/reviews.json" ;;
  *"/check-runs") cat "$FAKE_DIR/runs.json" ;;
  *"/status") cat "$FAKE_DIR/status.json" ;;
  */commits/1111111111111111*) cat "$FAKE_DIR/head.json" ;;
  *"/commits/"*) cat "$FAKE_DIR/commit.json" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
printf '#!/bin/sh\necho TestOS 9\n' >"$tmp/bin/uname"
printf '#!/bin/sh\necho test-host\n' >"$tmp/bin/hostname"
chmod +x "$tmp/bin/uname" "$tmp/bin/hostname"

HEAD=1111111111111111111111111111111111111111
MERGE=2222222222222222222222222222222222222222
PR=https://github.com/o/r/pull/7
BASE='"state":"MERGED","mergedAt":"2026-11-25T10:00:00Z","mergedBy":{"login":"bob"},"mergeCommit":{"oid":"'$MERGE'"},"headRefOid":"'$HEAD'","baseRefName":"main"'
printf '%s\n' '{"parents":[{}],"commit":{"message":"feat: x (#7)\n\nbody"}}' >"$tmp/commit.json"

PARENT=3333333333333333333333333333333333333333
# bump_head <subject> <file> <patch>...: the merged head is a commit on PARENT with these files.
bump_head() {
  msg=$1; shift
  files=$(jq -cn '[range(0; $ARGS.positional | length; 2) as $i | {filename: $ARGS.positional[$i], patch: $ARGS.positional[$i + 1]}]' --args "$@") || exit 1
  jq -n --arg p "$PARENT" --arg m "$msg" --argjson f "$files" \
    '{parents: [{sha: $p}], commit: {message: $m}, files: $f}' >"$tmp/head.json"
}
# parent_review <commit> <body>: one COMMENTED review by me on that commit.
parent_review() {
  cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"$1","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/p1","body":"$2"}]
JSON
}
bump_msg="chore: bump version at merge (0.1.1)"
pkg_bump='@@ -1,4 +1,4 @@
 {
-  "version": "0.1.0",
+  "version": "0.1.1",
   "name": "x"
 }'
pin_bump='@@ -1 +1 @@
-rein install -g github:o/r#v0.1.0
+rein install -g github:o/r#v0.1.1'
bump_head "feat: x" # no files: the head is not a bump
# no_ci_no_reviews: a merged PR with no checks, no statuses, no reviews.
no_ci_no_reviews() {
  echo "{$BASE,\"reviewDecision\":\"\",\"labels\":[]}" >"$tmp/pr.json"
  echo '{"check_runs":[]}' >"$tmp/runs.json"
  echo '{"statuses":[]}' >"$tmp/status.json"
  echo '[]' >"$tmp/reviews.json"
}
# with_ci_and_reviews: one check run, one status, one review, one label.
with_ci_and_reviews() {
  echo "{$BASE,\"reviewDecision\":\"APPROVED\",\"labels\":[{\"name\":\"ready\"}]}" >"$tmp/pr.json"
  echo '{"check_runs":[{"name":"build","conclusion":"success","status":"completed"}]}' >"$tmp/runs.json"
  echo '{"statuses":[{"context":"ci/x","state":"failure"}]}' >"$tmp/status.json"
  # Agent review by me at the head (counted), a later one by alice (not counted).
  cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"$HEAD","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/r1","body":"🤖 Agent review (separate reviewer session)\nVerdict: no critical problems"},
 {"user":{"login":"alice"},"commit_id":"$HEAD","state":"COMMENTED","submitted_at":"2026-11-25T09:30:00Z","html_url":"https://x/r2","body":"Verdict: critical problems"}]
JSON
}
# record [VAR=value ...]: run the script with the stub gh and a clean env.
record() {
  env -u GITHUB_ACTIONS -u CLAUDE_SESSION_ID -u PR_MERGE_SESSION PATH="$tmp/bin:$PATH" \
    FAKE_DIR="$tmp" "$@" bash scripts/merge-record.sh "$PR" agent-1 model-x \
    pr-handling "$tmp/why.txt" 2>&1
}
has() {
  case $out in
    *"$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: want '$2' in: $out"; fail=1 ;;
  esac
}
lacks() {
  case $out in
    *"$2"*) echo "FAIL $1: found '$2'"; fail=1 ;;
    *) echo "ok   $1" ;;
  esac
}

no_ci_no_reviews
rm -f "$tmp/why.txt"
out=$(record)
[ "$(printf '%s\n' "$out" | head -n1)" = "🤖 Merge record" ] &&
  echo "ok   the body starts with the marker" ||
  { echo "FAIL the body does not start with the marker"; fail=1; }
has "no CI says local gate" 'no CI; local gate'
has "no reviews says none" '- none'
has "no agent review says none counted" 'Agent review: none counted'
has "no why file still prints" '(the agent gave no reasons)'
has "merged at is the GitHub time" '2026-11-25T10:00:00Z (UTC)'
has "merged by is the GitHub login" 'Merged by: bob'
has "agent and model print" 'Merged-By-Agent: agent-1'
has "the model prints" 'Merged-By-Model: model-x'
has "the identity lines are list items" '- Merged-By-Model: model-x'
has "trigger prints" 'Trigger: pr-handling'
has "the version comes from package.json" 'pr-merge 0.'
has "both SHAs print" "Head merged: \`$HEAD\`"
has "the merge SHA prints with its method" "\`$MERGE\` (squash (inferred))"
lacks "no Actions env prints no workflow" 'Workflow:'
has "no session env prints an unverified session" 'Merged-By-Session: unverified'

with_ci_and_reviews
printf '%s\n' '- version-only rule: passed' '- review verdict: https://x/1' >"$tmp/why.txt"
out=$(record)
has "a check run prints with its conclusion" '- build: success'
has "a status prints with its state" '- ci/x: failure'
has "a review prints author and state" '- alice: COMMENTED at 1111111'
has "the review decision prints" 'Review decision: APPROVED'
has "labels print" 'Labels: ready'
has "the why file text prints" '- version-only rule: passed'
has "the checks are collapsed" '<details>'
has "the counted agent review prints with its time" \
  'Agent review: no critical problems by me at 2026-11-25T09:00:00Z'
lacks "a verdict by another login is not counted" 'by alice'

out=$(record GITHUB_ACTIONS=true GITHUB_WORKFLOW=merge RUNNER_NAME=pi-1 \
  GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=99 \
  CLAUDE_SESSION_ID=sess-42)
has "Actions env prints the workflow" 'Workflow: merge'
has "Actions env prints the runner" 'Runner: pi-1'
has "Actions env prints the run URL" 'https://github.com/o/r/actions/runs/99'
has "a session id prints" 'Merged-By-Session: sess-42'
[ -n "$SAMPLE_OUT" ] && printf '%s\n' "$out" >"$SAMPLE_OUT"

out=$(record PR_MERGE_MODEL=qwen-env PR_MERGE_AGENT=pi-env)
has "env model wins over the argument" 'Merged-By-Model: qwen-env'
lacks "env model replaces the argument" 'Merged-By-Model: model-x'
has "env agent wins over the argument" 'Merged-By-Agent: pi-env'
out=$(record PR_MERGE_MODEL= PR_MERGE_AGENT=)
has "empty env model falls back to the argument" 'Merged-By-Model: model-x'
has "empty env agent falls back to the argument" 'Merged-By-Agent: agent-1'
out=$(record PR_MERGE_SESSION=pi-5 CLAUDE_SESSION_ID=sess-42)
has "PR_MERGE_SESSION names the session before the Claude id" 'Merged-By-Session: pi-5'
out=$(record)
has "the OS line comes from the identity source" 'Merged-By-OS: TestOS 9'
has "the host line comes from the identity source" 'Merged-By-Host: test-host'
out=$(record VISIBILITY=PUBLIC)
has "a public repo redacts the host line" 'Merged-By-Host: redacted'
lacks "a public repo does not name the host" 'test-host'
ids=$(printf '%s\n' "$out" | grep -o 'Merged-By-[A-Za-z]*' | tr '\n' ' ')
if [ "$ids" = "Merged-By-Agent Merged-By-Model Merged-By-Session Merged-By-OS Merged-By-Host " ]; then
  echo "ok   the five identity lines print in order"
else
  echo "FAIL the identity lines: $ids"; fail=1
fi
# A rebase keeps the commits: the record says so, and names no commit identity.
echo '{"parents":[{}],"commit":{"message":"feat: x"}}' >"$tmp/commit.json"
out=$(record)
has "a rebase prints the commit identity line" '- Commit identity: none (rebase keeps commits)'
has "a rebase still records the merger identity" '- Merged-By-Model: model-x'
printf '%s\n' '{"parents":[{}],"commit":{"message":"feat: x (#7)\n\nbody"}}' >"$tmp/commit.json"
out=$(record)
lacks "a squash prints no commit identity line" 'Commit identity'

# one_review BODY: one COMMENTED review by me at the head, text BODY.
one_review() {
  cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"$HEAD","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/r1","body":"$1"}]
JSON
}
one_review "Verdict: no critical problems"
out=$(record)
has "the exact clean verdict line counts" 'Agent review: no critical problems by me'
one_review "No critical problems."
out=$(record)
has "a bare No critical problems. does not count" 'Agent review: none counted'
one_review "verdict: no critical problems"
out=$(record)
has "a lowercase clean verdict does not count" 'Agent review: none counted'
one_review "Looks good, no verdict."
out=$(record)
has "a COMMENTED-only review by me prints in the latest reviews" '- me: COMMENTED at 1111111'
has "no verdict at all says none counted" 'Agent review: none counted'
cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"Alice"},"commit_id":"$HEAD","state":"APPROVED","submitted_at":"2026-11-25T08:00:00Z","html_url":"https://x/a1","body":""},
 {"user":{"login":"Alice"},"commit_id":"$HEAD","state":"COMMENTED","submitted_at":"2026-11-25T08:30:00Z","html_url":"https://x/a2","body":"nit"},
 {"user":{"login":"bob"},"commit_id":"$HEAD","state":"PENDING","html_url":"https://x/b1","body":""}]
JSON
out=$(record)
has "a later comment does not hide an approval, and the login keeps its case" '- Alice: APPROVED at 1111111'
lacks "a pending review does not print" 'bob: PENDING'
cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"carol"},"commit_id":"$HEAD","state":"APPROVED","submitted_at":"2026-11-25T08:00:00Z","html_url":"https://x/c1","body":""},
 {"user":{"login":"carol"},"commit_id":"$HEAD","state":"DISMISSED","submitted_at":"2026-11-25T08:30:00Z","html_url":"https://x/c2","body":"a change request that was dismissed: GitHub sets its own state to DISMISSED"},
 {"user":{"login":"dave"},"commit_id":null,"state":"COMMENTED","submitted_at":"2026-11-25T08:40:00Z","html_url":"https://x/d1","body":""}]
JSON
out=$(record)
has "a dismissed change request leaves the earlier approval, as on GitHub" '- carol: APPROVED at 1111111'
has "a null commit id prints unknown" '- dave: COMMENTED at unknown'
lacks "a null commit id never prints null" 'at null'
echo '[{"user":{"login":"bob"},"commit_id":"'$HEAD'","state":"PENDING","html_url":"https://x/b1","body":""}]' >"$tmp/reviews.json"
out=$(record)
has "a pending-only list says none" "- Latest reviews:
  - none"
cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"$HEAD","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/h1","body":"Verdict: critical problems"},
 {"user":{"login":"me"},"commit_id":"3333333333333333333333333333333333333333","state":"COMMENTED","submitted_at":"2026-11-25T10:00:00Z","html_url":"https://x/e1","body":"Verdict: no critical problems"}]
JSON
out=$(record)
has "the verdict at the head wins over a newer earlier-commit verdict" 'Agent review: critical problems by me at 2026-11-25T09:00:00Z'
lacks "the head verdict has no other-commit note" 'before the merged head'
cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"3333333333333333333333333333333333333333","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/r3","body":"Verdict: no critical problems"}]
JSON
out=$(record)
has "a clean verdict at an earlier commit counts" 'Agent review: no critical problems by me'
has "an earlier-commit verdict prints the note" '(at 3333333, not the merged head; later commits are not covered)'

out=$(record FAIL_USER=1); code=$?
[ "$code" = 0 ] || { echo "FAIL a failed login read exits $code, want 0"; fail=1; }
has "a failed login read still prints the record" '🤖 Merge record'
has "a failed login read says the agent review is unknown" \
  'Agent review: unknown (could not read reviews)'
out=$(record FAIL_REVIEWS=1); code=$?
[ "$code" = 0 ] || { echo "FAIL a failed reviews read exits $code, want 0"; fail=1; }
has "a failed reviews read still prints the record" '🤖 Merge record'
has "a failed reviews read says the agent review is unknown" \
  'Agent review: unknown (could not read reviews)'
has "a failed reviews read says the latest reviews are unknown" \
  '- unknown (could not read reviews)'
lacks "a failed reviews read does not say none counted" 'none counted'

# The reviewed head: a version-only bump is reviewed only through a clean verdict at its parent.
not_reviewed() { # <name>: no reviewed head is named, and the bump is unreviewed
  has "$1" 'Reviewed head: none ('
  lacks "$1: the parent is not named" "Reviewed head: \`$PARENT\`"
}
no_ci_no_reviews
parent_review "$PARENT" "Verdict: no critical problems"
bump_head "$bump_msg" package.json "$pkg_bump" README.md "$pin_bump"
out=$(record)
has "a clean version-only bump names its parent as reviewed" \
  "Reviewed head: \`$PARENT\` (the merged head is a version-only bump of the reviewed head)"
bump_head "feat: x" package.json "$pkg_bump" README.md "$pin_bump"
out=$(record)
has "the bump is proven by its files, not its subject" "Reviewed head: \`$PARENT\`"
# A later critical verdict at the parent overrides an earlier clean one.
cat >"$tmp/reviews.json" <<JSON
[{"user":{"login":"me"},"commit_id":"$PARENT","state":"COMMENTED","submitted_at":"2026-11-25T09:00:00Z","html_url":"https://x/p1","body":"Verdict: no critical problems"},
 {"user":{"login":"me"},"commit_id":"$PARENT","state":"COMMENTED","submitted_at":"2026-11-25T10:00:00Z","html_url":"https://x/p2","body":"Verdict: critical problems"}]
JSON
bump_head "$bump_msg" package.json "$pkg_bump" README.md "$pin_bump"
out=$(record)
not_reviewed "a later critical verdict at the parent is not reviewed"
parent_review "$PARENT" "Verdict: no critical problems"
bump_head "feat: x" src/x.js '@@ -1 +1 @@
-a
+b'
out=$(record)
lacks "a non-bump head is not claimed as reviewed" "the merged head was reviewed"
has "a non-bump head points to its Agent review verdict" "its verdict is in Agent review above"
bump_head "$bump_msg" package.json "$pkg_bump" docs/Readme.MD "$pin_bump"
out=$(record)
has "a README at a non-root, differently cased path is checked as a pin" "Reviewed head: \`$PARENT\`"
bump_head "$bump_msg" package.json "$pkg_bump" README.md '@@ -1 +1 @@
-rein install -g "x@git+https://github.com/O/R.git#v0.1.0"
+rein install -g "x@git+https://github.com/O/R.git#v0.1.1"'
out=$(record)
has "the quoted install form of the pin is checked too" "Reviewed head: \`$PARENT\`"
bump_head "$bump_msg" package.json "$pkg_bump" README.md '@@ -1 +1 @@
-Install here
+Install now'
out=$(record)
not_reviewed "a README line that is not a pin is not reviewed"
bump_head "$bump_msg" package.json '@@ -1,6 +1,6 @@
 {
-  "version": "0.1.0",
+  "version": "0.1.1",
   "config": {
-    "version": "1.0.0",
+    "version": "1.0.1"
   }
 }' README.md "$pin_bump"
out=$(record)
not_reviewed "a nested version line is not reviewed"
bump_head "$bump_msg" package.json '@@ -1,3 +1,3 @@
 {
-  "keywords": ["version"],
+  "keywords": ["bump"],
   "name": "x"
 }' README.md "$pin_bump"
out=$(record)
not_reviewed "a keywords line with the word version is not reviewed"
bump_head "$bump_msg" package.json "$pkg_bump" README.md "$pin_bump" src/app.js '@@ -1 +1 @@
-a
+b'
out=$(record)
not_reviewed "a bump-named commit with a code file is not reviewed"
bump_head "$bump_msg" package.json "$pkg_bump" README.md "$pin_bump"
parent_review "$HEAD" "Verdict: no critical problems"
out=$(record)
not_reviewed "a clean verdict only on the bump itself is not a parent verdict"
parent_review "$PARENT" "Verdict: critical problems"
out=$(record)
not_reviewed "a critical verdict at the parent is not reviewed"

out=$(bash scripts/merge-record.sh 2>&1); code=$?
[ "$code" = 2 ] && has "no arguments print usage" 'usage: merge-record.sh' ||
  { echo "FAIL no arguments exit $code, want 2"; fail=1; }
echo "{\"state\":\"OPEN\"}" >"$tmp/pr.json"
out=$(record); has "an open PR is refused" 'is not merged'
exit $fail
