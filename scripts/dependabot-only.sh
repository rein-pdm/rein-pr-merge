#!/usr/bin/env bash
# Print true only when a PR is by Dependabot and every commit on it is by
# Dependabot or by the account gh acts as. A commit by Dependabot, or one
# committed by web-flow, must be verified. Any failed or partial read, and any
# parse error, prints false and exits 0. A PR that is not a URL or owner/repo#N
# prints nothing and exits 2. Fail closed: no other output is ever a yes.
# Usage: dependabot-only.sh <pr-url | owner/repo#N>
dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: dependabot-only.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
number="${url##*/}"
me=""

# is_bot_or_me <login> <type>: the Dependabot bot, or the account gh acts as.
is_bot_or_me() {
  [[ "$1" == "$me" || ( "$1" == "dependabot[bot]" && "$2" == Bot ) ]]
}

# dependabot_only: exit 0 only when every read succeeds and every check holds.
# Each step ends in "|| return 1", so a failed call never reads as a yes.
# gh --paginate applies --jq to each page; the commit list is read in one pass.
# shortcut: the commits API lists at most 250 commits, so a longer PR fails the count check and prints false, upgrade when a PR needs more.
dependabot_only() {
  local pr rows count=0 last="" sha a_login a_type c_login c_type verified
  local p_login p_type p_commits p_head
  pr=$(gh api "repos/$repo/pulls/$number" --jq '[(.user.login // ""), (.user.type // ""), (.commits | tostring), (.head.sha // "")] | join("|")' 2>/dev/null) || return 1
  IFS='|' read -r p_login p_type p_commits p_head <<<"$pr"
  [[ "$p_login" == "dependabot[bot]" && "$p_type" == Bot ]] || return 1
  [[ "$p_commits" =~ ^[1-9][0-9]*$ && -n "$p_head" ]] || return 1
  me=$(gh api user --jq .login 2>/dev/null) || return 1
  [[ -n "$me" ]] || return 1
  rows=$(gh api --paginate "repos/$repo/pulls/$number/commits" --jq '.[] | [(.sha // ""), (.author.login // ""), (.author.type // ""), (.committer.login // ""), (.committer.type // ""), ((.commit.verification.verified // false) | tostring)] | join("|")' 2>/dev/null) || return 1
  [[ -n "$rows" ]] || return 1
  while IFS='|' read -r sha a_login a_type c_login c_type verified; do
    count=$((count + 1))
    last=$sha
    is_bot_or_me "$a_login" "$a_type" || return 1
    { is_bot_or_me "$c_login" "$c_type" || [[ "$c_login" == web-flow ]]; } || return 1
    if [[ ( "$a_login" == "dependabot[bot]" && "$a_type" == Bot ) || "$c_login" == web-flow ]]; then
      [[ "$verified" == true ]] || return 1
    fi
  done <<<"$rows"
  [[ "$count" == "$p_commits" && "$last" == "$p_head" ]]
}

if dependabot_only; then
  echo true
else
  echo false
fi
exit 0
