#!/usr/bin/env bash
# Offline checks of scripts/cloud-bin/gh with a fake gh that refuses GraphQL
# and serves REST replies from $tmp/reply.
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export FAKE_DIR="$tmp"
failed=0

cat >"$FAKE_DIR/gh" <<'FAKE'
#!/usr/bin/env bash
if [[ "$1" != api || "${2:-}" == graphql ]]; then
  [[ -z "${FAKE_OK:-}" ]] || { echo real; exit 0; }
  echo "HTTP 403: GitHub GraphQL is not available from Claude Code sessions" >&2
  exit 1
fi
echo "$*" >>"$FAKE_DIR/log"
jqx="."
for ((i = 1; i <= $#; i++)); do
  [[ "${!i}" != --jq ]] || { j=$((i + 1)); jqx="${!j}"; }
done
case "$*" in
  *ccr/review_threads*) file=threads ;;
  *pulls/7/comments*) file=comments ;;
  *issues/9/comments*) file=none ;;
  *issues/9*) file=issue ;;
  *check-runs*) file=runs ;;
  *statuses*) file=statuses ;;
  *) file=pull ;;
esac
[[ -f "$FAKE_DIR/$file" ]] || { echo "HTTP 403" >&2; exit 1; }
jq -r "$jqx" "$FAKE_DIR/$file"
FAKE
chmod +x "$tmp/gh"

cgh() { PATH="$dir/cloud-bin:$tmp:$PATH" gh "$@" 2>"$tmp/err"; }
check() {
  if [[ "$2" == "$3" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: got '$2', want '$3'"
    failed=1
  fi
}

pull() {
  jq -n --argjson merged "$1" '{number: 7, title: "t", merged: $merged, state: "open",
    mergeable_state: "behind", head: {sha: "abc", ref: "f", repo: {full_name: "o/r",
    name: "r", owner: {login: "o"}}}, base: {ref: "main", repo: {full_name: "o/r"}},
    user: {type: "Bot", login: "x[bot]"}}' >"$tmp/pull"
}
runs() {
  printf '%s\n' "{\"check_runs\":[{\"id\":1,\"name\":\"a\",\"app\":{\"slug\":\"s\"},\"status\":\"$1\",\"conclusion\":$2}]}" >"$tmp/runs"
}
url=https://github.com/o/r/pull/7

pull false
check "view reads the head" "$(cgh pr view 7 -R o/r --json headRefOid --jq .headRefOid)" abc
check "view upper-cases the merge state" "$(cgh pr view "$url" --json mergeStateStatus --jq .mergeStateStatus)" BEHIND
check "view names a bot as gh does" "$(cgh pr view "$url" --json author --jq .author.login)" app/x
pull true
check "a merged PR reads MERGED" "$(cgh pr view "$url" --json state --jq .state)" MERGED
cgh pr view "$url" --json reviews >/dev/null
check "an unknown field fails" "$?" 1

echo '[]' >"$tmp/statuses"
runs completed '"success"'
cgh pr checks "$url" >/dev/null
check "a green head passes" "$?" 0
runs completed '"failure"'
cgh pr checks "$url" >/dev/null
check "a red head fails" "$?" 1
runs queued null
cgh pr checks "$url" >/dev/null
check "a pending head exits 8" "$?" 8
runs completed '"success"'
echo '[{"id":2,"context":"ci","state":"failure"}]' >"$tmp/statuses"
cgh pr checks "$url" >/dev/null
check "a red commit status fails" "$?" 1
rm "$tmp/statuses"
cgh pr checks "$url" >/dev/null
check "unreadable statuses fail" "$?" 1
echo '[]' >"$tmp/statuses"
echo '{"check_runs":[]}' >"$tmp/runs"
cgh pr checks "$url" >/dev/null
check "no checks is not green" "$?" 1

: >"$tmp/log"
cgh pr merge "$url" --squash >/dev/null
check "a merge with no head pin fails" "$?" 1
cgh pr merge "$url" --squash --admin --match-head-commit abc >/dev/null
check "a merge with an unknown flag fails" "$?" 1
check "neither made a call" "$(cat "$tmp/log")" ""
echo '{}' >"$tmp/pull"
cgh pr merge "$url" --squash --subject s --match-head-commit abc >/dev/null
check "a pinned merge goes over REST" "$(cat "$tmp/log")" \
  "api -X PUT repos/o/r/pulls/7/merge -f merge_method=squash -f sha=abc -f commit_title=s"

: >"$tmp/log"
cgh pr comment "$url" --body hi >/dev/null
check "a comment posts to the issue of the PR" \
  "$(grep -c '^api repos/o/r/issues/7/comments -F body=@' "$tmp/log")" 1
: >"$tmp/log"
cgh pr comment "$url" >/dev/null
check "a comment with no body fails" "$?" 1
cgh pr list -R o/r --json number --search x --head f >/dev/null
check "a search with a head filter fails" "$?" 1
check "neither wrote anything" "$(cat "$tmp/log")" ""

echo '[{"resolved":false},{"resolved":true}]' >"$tmp/threads"
q='query($after: String) { repository(owner: $o, name: $n) { pullRequest(number: $p) { reviewThreads(first: 100, after: $after) { pageInfo { hasNextPage endCursor } nodes { isResolved } } } } }'
check "review threads come from the REST route" \
  "$(cgh api graphql -f owner=o -f name=r -F number=7 -F after=null -f query="$q" \
    --jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved | not)] | length')" 1
echo '[{"resolved":false,"comment_ids":[1]}]' >"$tmp/threads"
echo '[{"id":1,"body":"hi","created_at":"2026-01-01T00:00:00Z","user":{"login":"u"}}]' >"$tmp/comments"
q2='query($endCursor: String) { repository(owner: $o, name: $n) { pullRequest(number: $p) { reviewThreads(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { isResolved comments(last: 100) { nodes { body createdAt author { login } } } } } } } }'
check "a thread comes with its comments" \
  "$(cgh api graphql --paginate -f owner=o -f name=r -F number=7 -f query="$q2" \
    --jq '.data.repository.pullRequest.reviewThreads.nodes[].comments.nodes[].author.login')" u
cgh api graphql -f query='query { viewer { login } }' >/dev/null
check "any other GraphQL query fails" "$?" 1

echo '{"number":9,"title":"T","body":"b","html_url":"u9"}' >"$tmp/issue"
: >"$tmp/none"
check "an issue is viewed over REST" "$(cgh issue view 9 --repo o/r --json url --jq .url)" u9

mkdir "$tmp/copy" && cp "$dir/cloud-bin/gh" "$tmp/copy/gh"
check "a second copy of the wrapper is skipped" \
  "$(PATH="$dir/cloud-bin:$tmp/copy:$tmp:$PATH" FAKE_OK=1 timeout 20 gh pr view 7 -R o/r)" real

echo '{"state":"open","labels":[]}' >"$tmp/pull"
check "an open pull request has no merge time or labels" \
  "$(cgh pr view 7 -R o/r --json mergedAt,mergedBy,labels --jq '"\(.mergedAt)/\(.mergedBy)/\(.labels | length)"')" null/null/0

check "a working gh is left alone" "$(FAKE_OK=1 cgh pr view 7 -R o/r)" real

[[ $failed -eq 0 ]] && echo "all cloud gh checks passed"
exit $failed
