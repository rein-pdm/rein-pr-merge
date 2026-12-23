#!/usr/bin/env bash
# Print the squash commit message of a PR: the subject on line 1, then the body.
# Usage: squash-message.sh <pr-url | owner/repo#N>
# The subject is the PR title and " (#N)", as GitHub writes it. The body is the
# commit messages as GitHub writes them (one commit: its body; more: "* title"
# and body per commit). Every Co-Authored-By line naming a Claude Haiku model
# (any form, such as "Claude Haiku 5.5" or "claude-3-5-haiku") is dropped.
# Other Co-Authored-By lines move to the end, once each. If a Haiku line was
# dropped and no Claude co-author name is left, the env var PR_MERGE_COAUTHOR (a
# full "Co-Authored-By: ..." line) is added when it is set.
# A usage error prints nothing on stdout and exits 2.
set -euo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: squash-message.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi

repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
number="${url##*/}"
pr="$(gh pr view "$number" --repo "$repo" --json title,number)"
# REST gives each full commit message (GraphQL cuts a long headline) and pages
# past 100 commits. ponytail: GitHub lists at most 250 commits of a PR here.
gh api --paginate --slurp "repos/$repo/pulls/$number/commits" | jq -r --arg extra "${PR_MERGE_COAUTHOR:-}" --argjson pr "$pr" '
  def co: test("^co-authored-by:"; "i");
  def haiku: test("^co-authored-by:[^<]*claude[^<]*haiku"; "i");
  def claude: test("^co-authored-by:[[:space:]]*claude([[:space:]-]|$)"; "i");
  def blank: test("^\\s*$");
  def rstrip: until(length == 0 or (.[-1] | blank | not); .[:-1]);
  def lstrip: until(length == 0 or (.[0] | blank | not); .[1:]);
  (add // []) as $commits
  | ($commits | length) as $n
  | [$commits[] | (.commit.message | gsub("\r"; "") | split("\n")) as $m | {
      head: $m[0],
      lines: ($m[1:] | lstrip)
    }] as $cs
  | [$cs[].lines[] | select(co)] as $trailers
  | ($trailers | map(select(haiku | not)) | reduce .[] as $t ([]; if index([$t]) then . else . + [$t] end)) as $keep
  | ($trailers | map(select(haiku)) | length) as $dropped
  | (if $dropped > 0 and ($keep | map(claude) | any | not) and $extra != ""
     then $keep + [$extra] else $keep end) as $final
  | [$cs[] | (.lines | map(select(co | not)) | rstrip) as $b
     | if $n > 1 then "* " + .head + (if ($b | length) > 0 then "\n\n" + ($b | join("\n")) else "" end)
       else ($b | join("\n")) end
    ] as $blocks
  | ($pr.title + " (#" + ($pr.number | tostring) + ")"),
    ([$blocks[] | select(. != "")] + (if ($final | length) > 0 then [$final | join("\n")] else [] end) | join("\n\n"))
'
