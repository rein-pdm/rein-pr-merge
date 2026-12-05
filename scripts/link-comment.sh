#!/usr/bin/env bash
# Print `present` when a comment by the authenticated login on the PR starts
# with 🤖 and links the issue, else `absent`. A link to issue 70 does not
# count for issue 7. A bad PR ref or issue link exits 2. An API error exits 1.
# Usage: link-comment.sh <pr-url | owner/repo#N> <issue-url>
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: link-comment.sh <pr-url | owner/repo#N> <issue-url>" >&2
  exit 2
fi
issue="${2:-}"
if ! [[ "$issue" =~ ^https://github\.com/[^/]+/[^/]+/issues/[0-9]+$ ]]; then
  echo "link-comment: not an issue link: $issue" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%%/pull/*}"
num="${url##*/}"
# The link must end at the issue number, so /issues/7 never matches /issues/70.
# A short #N reference in the same repository counts too.
inum="${issue##*/}"
re="(${issue//./\\.}|#${inum})([^0-9]|\$)"
login="$(gh api user --jq .login)" || exit 1
comments="$(gh api --paginate "repos/$repo/issues/$num/comments")" || exit 1
found="$(printf '%s' "$comments" | jq -rs --arg l "$login" --arg re "$re" '
  [.[][] | (.body // "") as $b | select(.user.login == $l
    and ($b | startswith("🤖")) and ($b | test($re)))] | length > 0')" || exit 1
if [ "$found" = true ]; then
  echo present
else
  echo absent
fi
exit 0
