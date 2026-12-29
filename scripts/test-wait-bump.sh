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
printf 'echo "${CLAIM:-none}"\n' >"$tmp/claim/scripts/claim.sh"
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
case "$1 $2 $path" in
  "pr view "*) out "{\"state\":\"OPEN\",\"isDraft\":false,\"headRefOid\":\"$HEAD_SHA\",\"baseRefName\":\"main\"}" ;;
  "pr checks "*) echo "$CHECKS" ;;
  *compare/main...*) out "{\"behind_by\":$BEHIND}" ;;
  *compare/*) out "$COMPARE" ;;
  */check-runs*) out '{"check_runs":[{"name":"test"}]}' ;;
  */status\?*) out '{"statuses":[]}' ;;
  */commits/*) out '{"commit":{"committer":{"date":"2026-01-01T00:00:00Z"}}}' ;;
  */reviews) out "$REVIEWS" ;;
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
expect "a moved base ends" end "base moved" BEHIND=1
expect "a new review ends" end "review or comment" REVIEWS='[{"id":1,"submitted_at":"2026-01-02T00:00:00Z"}]'
expect "another session's claim ends" end "claimed" CLAIM=other-active

exit $fail
