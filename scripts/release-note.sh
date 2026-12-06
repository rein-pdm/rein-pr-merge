#!/usr/bin/env bash
# Print one JSON line {"state": "recorded"|"missing"|"unclaimed"|"unreadable", "error": ...}.
# Only comments by the account this agent acts as count.
# recorded: an after-merge release comment is on the PR after the last claim,
#   or a release comment of this account is later than the merge time (merged_at).
#   Its body starts with 🤖 Released by. An after-merge one has the line
#   "- After-merge: <pr-url>".
# missing: a claim is active (the last claim or release by this account is a
#   claim), and no after-merge release comment is on it after that claim.
# unclaimed: no claim of this account is active, so none is released.
# unreadable: a read failed, and error holds its message.
# Exits 0 for every state once the link is valid.
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: release-note.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
owner=${BASH_REMATCH[1]}
repo=${BASH_REMATCH[2]}
number=${BASH_REMATCH[3]}
pr="https://github.com/$owner/$repo/pull/$number"
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

fail() {
  jq -cn --arg e "$(cat "$err")" --arg d "$1" \
    '{state: "unreadable", error: ($e | if . == "" then $d else . end)}'
  exit 0
}
login="$(gh api user --jq .login 2>"$err")" || fail "gh api user failed"
lines="$(gh api --paginate "repos/$owner/$repo/issues/$number/comments" \
  --jq '.[] | tojson' 2>"$err")" || fail "comment read failed"
merged="$(gh api "repos/$owner/$repo/pulls/$number" --jq '.merged_at // ""' \
  2>"$err")" || fail "merge time read failed"
state="$(jq -s -r --arg me "$login" --arg pr "$pr" --arg merged "$merged" '
  def mine: .user.login == $me;
  def is_claim: (.body // "") | startswith("🤖 Claimed by");
  def is_release: (.body // "") | startswith("🤖 Released by");
  def is_after: is_release and ((.body | split("\n")) | any(. == "- After-merge: " + $pr));
  def after_merge: is_release and $merged != "" and .created_at > $merged;
  (map(select(mine and is_claim) | .created_at) | max // "") as $claimed
  | (map(select(mine and ((is_after and .created_at > $claimed) or after_merge)))
    | length > 0) as $recorded
  | (map(select(mine and (is_claim or is_release))) | sort_by(.created_at)
    | last | if . == null then false else is_claim end) as $active
  | if $recorded then "recorded" elif $active then "missing" else "unclaimed" end
' <<<"$lines" 2>"$err")" || fail "comment parse failed"
jq -cn --arg s "$state" '{state: $s, error: "-"}'
