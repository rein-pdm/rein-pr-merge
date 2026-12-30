#!/usr/bin/env bash
# wait-bump.sh with a stub gh: a version-only commit with green checks answers
# failure none, which merges; every other case names a failure.
cd "$(dirname "$0")" || exit 1
fail=0
OLD=1111111111111111111111111111111111111111
NEW=2222222222222222222222222222222222222222
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/claim/scripts"
cat >"$tmp/claim/scripts/claim.sh" <<'STUB'
if [[ "$1" == renew ]]; then
  [[ -z "${RENEW_FAILS:-}" ]] || { : >"$0.refused"; echo "renew refused" >&2; exit 3; }
  echo posted
elif [[ -f "$0.refused" ]]; then
  rm "$0.refused"
  [[ "$AFTER" != unread ]] || { echo "status down" >&2; exit 1; }
  echo "$AFTER"
else
  [[ "${CLAIM:-}" != unread ]] || { echo "status down" >&2; exit 1; }
  echo "${CLAIM:-none}"
fi
STUB
# The stub applies --jq to a fixture, as gh does.
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
jq_expr="" path=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in
    --jq) jq_expr="${args[i + 1]}" ;;
    repos/*) path="${args[i]}" ;;
  esac
done
out() { if [[ -n "$jq_expr" ]]; then jq -r "$jq_expr" <<<"$1"; else echo "$1"; fi; }
if [[ -n "${FAIL:-}" && "$*" == *"$FAIL"* ]]; then
  echo "${FAIL_TEXT:-gh: HTTP 500}" >&2
  exit 1
fi
case "$1 $2 $path" in
  "pr view "*) out "{\"state\":\"OPEN\",\"isDraft\":false,\"headRefOid\":\"$HEAD_SHA\",\"baseRefName\":\"main\",\"reviewDecision\":\"${DECISION:-}\"}" ;;
  "pr checks "*) echo "$CHECKS" ;;
  *compare/main...*) out "{\"behind_by\":$BEHIND}" ;;
  *compare/*) out "$COMPARE" ;;
  */check-runs*) out '{"check_runs":[{"name":"test"}]}' ;;
  */status\?*) out '{"statuses":[]}' ;;
  */commits/*) out '{"commit":{"committer":{"date":"2026-01-01T00:00:00Z"}}}' ;;
  */reviews) out "$REVIEWS" ;;
  */issues/*/comments) out "${COMMENTS:-[]}" ;;
  */comments) out '[]' ;;
  *) echo "stub: unexpected $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

compare() { # compare <files json>
  jq -cn --arg p "$OLD" --argjson f "$1" \
    '{status: "ahead", total_commits: 1, commits: [{parents: [{sha: $p}]}], files: $f}'
}
file() { # file <name> <patch>
  jq -cn --arg n "$1" --arg p "$2" '{filename: $n, status: "modified", patch: $p}'
}
PKG="$(file package.json $'@@ -1,3 +1,3 @@\n {\n-  "version": "1.0.0",\n+  "version": "1.0.1",\n }')"
PIN="$(file README.md $'@@ -1 +1 @@\n-rein install -g github:o/r#v0.9.0\n+rein install -g github:o/r#v1.0.1')"
export HEAD_SHA=$NEW BEHIND=0 REVIEWS='[]' CLAIM=none
export CHECKS='[{"name":"test","bucket":"pass"}]'
export COMPARE
COMPARE="$(compare "[$PKG,$PIN]")"

# expect <name> <failure> <detail part> [VAR=value...]
expect() {
  local name="$1" result="$2" reason="$3" out
  shift 3
  out="$(env PATH="$tmp/bin:$PATH" REIN_PR_CLAIM_DIR="$tmp/claim" WAIT_BUMP_MAX=0 WAIT_BUMP_POLL=0 "$@" \
    bash ./wait-bump.sh 'owner/repo#1' $OLD $NEW)"
  if [[ "$(jq -r .failure <<<"$out")" == "$result" && "$(jq -r .detail <<<"$out")" == *"$reason"* ]]; then
    echo "ok   $name"
  else
    echo "FAIL $name: $out"
    fail=1
  fi
}
expect "a version-only commit with green checks merges" none -
expect "a commit with another file ends" not_version_only "more than the version" \
  COMPARE="$(compare "[$PKG,$(file a.js '+x')]")"
expect "another package.json line ends" not_version_only "more than the version" \
  COMPARE="$(compare "[$(file package.json $'-  "version": "1.0.0",\n+  "version": "1.0.1",\n+  "scripts": {},')]")"
expect "another README text ends" not_version_only "more than the version" \
  COMPARE="$(compare "[$PKG,$(file README.md $'-a #v0.9.0\n+b #v1.0.1')]")"
expect "a red check ends" check_failed "a check failed" CHECKS='[{"name":"test","bucket":"fail"}]'
expect "a check not yet registered times out" checks_timeout "in time" CHECKS='[{"name":"other","bucket":"pass"}]'
expect "a moved head names state and sha" pr_changed "read state OPEN, draft false, head $OLD" HEAD_SHA=$OLD
out="$(env PATH="$tmp/bin:$PATH" REIN_PR_CLAIM_DIR="$tmp/claim" HEAD_SHA=$OLD bash ./wait-bump.sh 'owner/repo#1' $OLD $NEW)"
# rein refuses an empty answer field.
if jq -e 'all(.[]; . != "")' <<<"$out" >/dev/null; then echo "ok   no empty field"; else echo "FAIL no empty field: $out"; fail=1; fi
expect "a moved base ends" base_moved "base moved" BEHIND=1
expect "a new review ends" new_comment "review or comment" REVIEWS='[{"id":1,"submitted_at":"2026-01-02T00:00:00Z"}]'
expect "an older change request ends" changes_requested "requests changes" DECISION=CHANGES_REQUESTED
expect "another session's claim is not released" claimed "another session" CLAIM=other-active
expect "a held claim is renewed and merges" none - CLAIM=mine
expect "a failed renew of a held claim ends" renew_failed "renew the claim: renew refused" CLAIM=mine RENEW_FAILS=1 AFTER=mine
for after in other-active other-expired; do
  expect "a failed renew releases nothing: $after" claimed "another session" CLAIM=mine RENEW_FAILS=1 AFTER=$after
done
expect "an unread claim after a failed renew releases nothing" claim_unknown "status down" CLAIM=mine RENEW_FAILS=1 AFTER=unread
expect "an unread claim releases nothing" claim_unknown "status down" CLAIM=unread
expect "a jq error is not a version change" diff_unreadable "cannot check the diff: jq" COMPARE="$(compare '"x"')"
expect "checks that are no JSON name their first line" checks_unreadable "cannot read the checks: oops" CHECKS=oops
expect "a failed temp folder still answers" script_failed "temp folder. Run code: " TMPDIR=/nonexistent
expect "an unexpected error names its line and stderr" script_failed "failed at line" WAIT_BUMP_MAX=60 WAIT_BUMP_POLL=x CHECKS='[{"name":"test","bucket":"pending"}]'
expect "bot comments and claim notes do not count" none - \
  COMMENTS='[{"id":1,"created_at":"2026-01-02T00:00:00Z","user":{"type":"Bot"},"body":"x"},{"id":2,"created_at":"2026-01-02T00:00:00Z","user":{"type":"User"},"body":"🤖 Claimed by a"}]'
expect "a new comment ends" new_comment "review or comment" \
  COMMENTS='[{"id":1,"created_at":"2026-01-02T00:00:00Z","user":{"type":"User"},"body":"wait"}]'
# A failed read ends the run, names the read and its error, and gives a run code.
for read in "compare/$OLD=read the bump commit" "check-runs=read the check runs of the accepted head" "status?=read the statuses of the accepted head" \
  "pr view=read the pull request" "pr checks=read the checks" "compare/main=compare the head with the base" \
  "/commits/$NEW --jq=read the date of the bump commit" "/reviews=read the reviews" "pulls/1/comments=read the review comments" \
  "issues/1/comments=read the comments"; do
  word=read_failed
  [[ "$read" != "pr checks="* ]] || word=checks_unreadable
  expect "a failed call ends: ${read##*=}" "$word" "${read##*=}: gh: HTTP 500. Run code: " FAIL="${read%=*}"
done
expect "no check on the new head yet times out" checks_timeout "in time: test" \
  FAIL="pr checks" FAIL_TEXT="no checks reported on the 'x' branch"

exit $fail
