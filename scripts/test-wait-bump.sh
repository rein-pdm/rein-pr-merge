#!/usr/bin/env bash
# wait-bump.sh with a stub gh: a version-only commit with green checks answers
# merge; every other case answers end.
cd "$(dirname "$0")" || exit 1
fail=0
OLD=1111111111111111111111111111111111111111
NEW=2222222222222222222222222222222222222222
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/claim/scripts"
cat >"$tmp/claim/scripts/claim.sh" <<'STUB'
if [[ "$1" == renew ]]; then
  [[ -z "${RENEW_FAILS:-}" ]] || { echo "renew refused" >&2; exit 3; }
  echo posted
else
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

# expect <name> <result> <reason part> [VAR=value...]
expect() {
  local name="$1" result="$2" reason="$3" out
  shift 3
  out="$(env PATH="$tmp/bin:$PATH" REIN_PR_CLAIM_DIR="$tmp/claim" WAIT_BUMP_MAX=0 WAIT_BUMP_POLL=0 "$@" \
    bash ./wait-bump.sh 'owner/repo#1' $OLD $NEW)"
  if [[ "$(jq -r .result <<<"$out")" == "$result" && "$(jq -r .reason <<<"$out")" == *"$reason"* ]]; then
    echo "ok   $name"
  else
    echo "FAIL $name: $out"
    fail=1
  fi
}
expect "a version-only commit with green checks merges" merge -
expect "a commit with another file ends" end "more than the version" \
  COMPARE="$(compare "[$PKG,$(file a.js '+x')]")"
expect "another package.json line ends" end "more than the version" \
  COMPARE="$(compare "[$(file package.json $'-  "version": "1.0.0",\n+  "version": "1.0.1",\n+  "scripts": {},')]")"
expect "another README text ends" end "more than the version" \
  COMPARE="$(compare "[$PKG,$(file README.md $'-a #v0.9.0\n+b #v1.0.1')]")"
expect "a red check ends" end "a check failed" CHECKS='[{"name":"test","bucket":"fail"}]'
expect "a check not yet registered times out" end "in time" CHECKS='[{"name":"other","bucket":"pass"}]'
expect "a moved head ends" end "head moved" HEAD_SHA=$OLD
out="$(env PATH="$tmp/bin:$PATH" REIN_PR_CLAIM_DIR="$tmp/claim" HEAD_SHA=$OLD bash ./wait-bump.sh 'owner/repo#1' $OLD $NEW)"
# rein refuses an empty answer field.
if jq -e 'all(.[]; . != "")' <<<"$out" >/dev/null; then echo "ok   no empty field"; else echo "FAIL no empty field: $out"; fail=1; fi
expect "a moved base ends" end "base moved" BEHIND=1
expect "a new review ends" end "review or comment" REVIEWS='[{"id":1,"submitted_at":"2026-01-02T00:00:00Z"}]'
expect "an older change request ends" end "requests changes" DECISION=CHANGES_REQUESTED
expect "another session's claim is not released" claimed "another session" CLAIM=other-active
expect "a held claim is renewed and merges" merge - CLAIM=mine
expect "a failed renew ends" end "renew the claim: renew refused" CLAIM=mine RENEW_FAILS=1
expect "bot comments and claim notes do not count" merge - \
  COMMENTS='[{"id":1,"created_at":"2026-01-02T00:00:00Z","user":{"type":"Bot"},"body":"x"},{"id":2,"created_at":"2026-01-02T00:00:00Z","user":{"type":"User"},"body":"🤖 Claimed by a"}]'
expect "a new comment ends" end "review or comment" \
  COMMENTS='[{"id":1,"created_at":"2026-01-02T00:00:00Z","user":{"type":"User"},"body":"wait"}]'
# A failed read ends the run, names the read and its error, and gives a run code.
for read in "compare/$OLD=read the bump commit" "check-runs=read the check runs of the accepted head" "status?=read the statuses of the accepted head" \
  "pr view=read the pull request" "pr checks=read the checks" "compare/main=compare the head with the base" \
  "/commits/$NEW --jq=read the date of the bump commit" "/reviews=read the reviews" "pulls/1/comments=read the review comments" \
  "issues/1/comments=read the comments"; do
  expect "a failed call ends: ${read##*=}" end "${read##*=}: gh: HTTP 500. Run code: " FAIL="${read%=*}"
done
expect "no check on the new head yet times out" end "in time: test" \
  FAIL="pr checks" FAIL_TEXT="no checks reported on the 'x' branch"

exit $fail
