#!/usr/bin/env bash
# Print one JSON line, {"failure": <word>, "detail": <text>}, that says whether a
# pull request is Dependabot-only. Only the word none lets the merge go on with
# no user request. The words: not_dependabot (the PR is not by dependabot[bot]),
# rejected (a check below failed), read_failed (a gh read failed, or gave data
# this script cannot read) and bad_ref (the link is not a PR; exit 2). Every
# word except none ends its detail with the run code, and prints one stderr line.
#
# none needs every check below to hold. A failed or partial read is never a yes.
#   - The PR is by dependabot[bot] with type Bot.
#   - The commit count and the last commit sha match the PR.
#     shortcut: the commits API lists at most 250 commits, so a longer PR is rejected, upgrade when a PR needs more.
#   - Every commit is by dependabot[bot] or by the account gh acts as, and is
#     committed by one of them or by web-flow.
#   - A commit by Dependabot, or one committed by web-flow, is verified.
#   - Every push to the head branch is by dependabot[bot] or the acting account,
#     and the newest push is the head sha. A commit whose email is forged, and
#     pushed by someone else, is rejected here.
# Known limits: a commit by the acting account is not checked for a signature,
# since an unsigned commit can carry that account's email; the push check covers
# who pushed it. A version bump commit made in a cloud session uses the local
# git identity; when that is not the acting account, a later run skips the PR.
# trusted-author.sh runs first; in a personal repository it can pass a PR with a
# foreign commit.
# Usage: author_gate/dependabot-only.sh <pr-url | owner/repo#N>
run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"

# finish <word> <detail>: print the JSON line and the stderr line, then exit.
# The detail is one line of at most 200 characters, then the run code.
finish() {
  local word=$1 text code=0
  text=$(printf '%s' "$2" | tr '\n' ' ' | cut -c1-200)
  [[ "$word" == none ]] || text="$text. Run code: $run_code"
  jq -cn --arg failure "$word" --arg detail "$text" '{failure: $failure, detail: $detail}'
  [[ "$word" == none ]] || echo "dependabot-only: $word: $text" >&2
  [[ "$word" == bad_ref ]] && code=2
  exit "$code"
}

tmp=$(mktemp -d) || finish read_failed "no temp directory"
trap 'rm -rf "$tmp"' EXIT
url=$("$(dirname "$0")/../scripts/pr-url.sh" "${1:-}") || finish bad_ref "usage: author_gate/dependabot-only.sh <pr-url | owner/repo#N>"
repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
number="${url##*/}"
me=""
GH_OUT=""

# gh_read <label> <gh args...>: sets GH_OUT to the output of gh. A failed call
# ends the script as read_failed, with the gh error text.
gh_read() {
  local label=$1
  shift
  GH_OUT=$("$@" 2>"$tmp/err") || finish read_failed "$label: gh failed. $(cat "$tmp/err")"
}

# is_bot_or_me <login> <type>: the Dependabot bot, or the account gh acts as.
is_bot_or_me() {
  [[ "$1" == "$me" || ( "$1" == "dependabot[bot]" && "$2" == Bot ) ]]
}

# dependabot_only: returns only when every check holds; otherwise it calls finish.
# gh --paginate applies --jq to each page; the commit list is read in one pass.
dependabot_only() {
  local rows act count=0 last="" sha a_login a_type c_login c_type verified
  local p_login p_type p_commits p_head p_ref after newest=1
  gh_read pulls gh api "repos/$repo/pulls/$number" --jq '[(.user.login // ""), (.user.type // ""), (.commits | tostring), (.head.sha // ""), (.head.ref // "")] | join("|")'
  IFS='|' read -r p_login p_type p_commits p_head p_ref <<<"$GH_OUT"
  [[ "$p_login" == "dependabot[bot]" && "$p_type" == Bot ]] \
    || finish not_dependabot "author is ${p_login:-no one} (${p_type:-no type})"
  [[ "$p_commits" =~ ^[1-9][0-9]*$ && -n "$p_head" && -n "$p_ref" ]] \
    || finish read_failed "pulls: the commit count, head sha or head branch is not readable"
  gh_read user gh api user --jq .login
  me=$GH_OUT
  [[ -n "$me" ]] || finish read_failed "user: the login is empty"

  gh_read activity gh api --paginate -X GET "repos/$repo/activity" -f ref="refs/heads/$p_ref" -F per_page=100 --jq '.[] | [(.after // ""), (.actor.login // ""), (.actor.type // "")] | join("|")'
  act=$GH_OUT
  [[ -n "$act" ]] || finish rejected "no push to the head branch is listed"
  while IFS='|' read -r after a_login a_type; do
    if (( newest )); then
      [[ "$after" == "$p_head" ]] || finish rejected "the newest push is $after, not the head $p_head"
      newest=0
    fi
    is_bot_or_me "$a_login" "$a_type" \
      || finish rejected "a push to the head branch is by ${a_login:-no one} (${a_type:-no type}), not dependabot[bot] or $me"
  done <<<"$act"

  gh_read commits gh api --paginate "repos/$repo/pulls/$number/commits" --jq '.[] | [(.sha // ""), (.author.login // ""), (.author.type // ""), (.committer.login // ""), (.committer.type // ""), ((.commit.verification.verified // false) | tostring)] | join("|")'
  rows=$GH_OUT
  [[ -n "$rows" ]] || finish rejected "the PR lists no commits"
  while IFS='|' read -r sha a_login a_type c_login c_type verified; do
    count=$((count + 1))
    last=$sha
    is_bot_or_me "$a_login" "$a_type" \
      || finish rejected "commit $sha is by ${a_login:-no one}, not dependabot[bot] or $me"
    { is_bot_or_me "$c_login" "$c_type" || [[ "$c_login" == web-flow ]]; } \
      || finish rejected "commit $sha is committed by ${c_login:-no one}"
    if [[ ( "$a_login" == "dependabot[bot]" && "$a_type" == Bot ) || "$c_login" == web-flow ]]; then
      [[ "$verified" == true ]] || finish rejected "commit $sha by Dependabot or web-flow is not verified"
    fi
  done <<<"$rows"
  [[ "$count" == "$p_commits" ]] \
    || finish rejected "the PR has $p_commits commits, the list has $count"
  [[ "$last" == "$p_head" ]] || finish rejected "the last commit $last is not the head $p_head"
}

dependabot_only
finish none ""
