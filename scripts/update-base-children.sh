#!/usr/bin/env bash
# Fire and forget: after a merge, update every open PR whose base is the
# branch the merged PR went into, when that PR has no conflicts and its author
# is the gh account or a trusted author (own-pr.sh, trusted-author.sh).
# Usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]
# The optional skip list holds PR numbers, separated by commas or spaces. Each
# listed PR is skipped without a read or an update.
# Prints one line, "started: log <path>", and returns at once. The work runs
# detached and writes one line per PR to the log:
#   updated: #N | conflict: #N | skipped: #N listed | skipped: #N unknown mergeable
#   skipped: #N other author | skipped: #N claimed (another session holds it)
#   skipped: #N claim unreadable | skipped: #N fork head
#   skipped: #N default branch unreadable
#   skipped: #N long-lived head <branch> | failed: #N <reason>
# then "done: base <branch>", or "failed: error at line N" on an API error.
# A failed update never fails the caller: GitHub refuses a PR with conflicts.
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]" >&2
  exit 2
fi
skip="${2:-}"
# Up to 9 digits per number: a longer one would overflow the arithmetic below.
skip_re='^[ ,]*[0-9]{1,9}([ ,]+[0-9]{1,9})*[ ,]*$'
if [[ -n "$skip" && ! "$skip" =~ $skip_re ]]; then
  echo "usage: update-base-children.sh <pr-url | owner/repo#N> [skip numbers]" >&2
  exit 2
fi
if [[ -n "$skip" ]]; then
  read -ra skip_nums <<<"${skip//,/ }"
  # Strip leading zeros so an entry such as "05" matches PR 5.
  for i in "${!skip_nums[@]}"; do skip_nums[$i]=$((10#${skip_nums[$i]})); done
  skip="${skip_nums[*]:-}"
fi

if [[ "${UPDATE_BASE_CHILDREN_WORKER:-}" != 1 ]]; then
  # Logs older than 7 days are removed, so they do not pile up.
  find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'update-base-children.*' -mtime +7 \
    -delete 2>/dev/null || true
  log="$(mktemp "${TMPDIR:-/tmp}/update-base-children.XXXXXX")"
  UPDATE_BASE_CHILDREN_WORKER=1 nohup setsid bash "$0" "$url" "$skip" \
    >"$log" 2>&1 </dev/null &
  echo "started: log $log"
  exit 0
fi

trap 'echo "failed: error at line $LINENO"; exit 1' ERR
wait_s="${UPDATE_BASE_CHILDREN_WAIT:-3}"
me="${REIN_SESSION_ID:-${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}}"
# No session id: no claim can be this run's, not even one with an unreadable
# session field, so every active claim counts as another session's.
[[ -n "$me" ]] || me="-no-session-"
# The claim status rules of rein-pr-handling's scripts/claim.sh read_status,
# where a claim whose code session is this run's also counts as mine.
claim_status='
  [.[] | select(startswith("🤖 Claimed by") or startswith("🤖 Released by"))]
  | last as $l
  | if $l == null or ($l | startswith("🤖 Released by")) then "none"
    else ($l | capture("session (?<s>[^,)]+)").s // "") as $s0
      | ($l | capture("code session (?<c>[^,)]+)").c // "") as $c
      | (if $c == $me then $c else $s0 end) as $s
      | (($l | capture("until (?<u>[0-9T:-]+Z)").u // "")
         | try (sub("(?<a>T[0-9]{2}:[0-9]{2})Z$"; "\(.a):00Z") | fromdateiso8601) catch null) as $u
      | if $u == null then (if $s == $me then "mine" else "other-active" end)
        elif $u <= now then (if $s == $me then "none" else "other-expired" end)
        elif $s == $me then "mine" else "other-active" end
    end'

[[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

if [[ "$(gh api "repos/$repo/pulls/$number" --jq .merged)" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi
base="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"

# Rows are number, base, head branch and head repo, tab-separated.
rows="$(gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
  --jq '.[] | [.number, .base.ref, .head.ref, (.head.repo.full_name // "")] | @tsv')"
bases="$(cut -f2 <<<"$rows")"
# An unknown default branch skips every child: no head can be judged.
default="$(gh api "repos/$repo" --jq .default_branch 2>/dev/null || true)"
while IFS=$'\t' read -r child child_base child_head child_head_repo; do
  [[ -n "$child" && "$child_base" == "$base" ]] || continue
  child_url="https://github.com/$repo/pull/$child"
  if [[ " $skip " == *" $child "* ]]; then
    echo "skipped: #$child listed"
    continue
  fi
  # Never push to another account's branch, unless its author is trusted.
  if [[ "$("$dir/own-pr.sh" "$child_url")" != true &&
    "$("$dir/trusted-author.sh" "$child_url" || true)" != true ]]; then
    echo "skipped: #$child other author"
    continue
  fi
  if [[ "${child_head_repo,,}" != "${repo,,}" ]]; then
    echo "skipped: #$child fork head"
    continue
  fi
  if [[ -z "$default" ]]; then
    echo "skipped: #$child default branch unreadable"
    continue
  fi
  # A long-lived head: the default branch, a protected branch, a usual
  # long-lived name, or the base of another open PR. The last one also holds a
  # stacked parent back: a base merge must never move a long-lived branch, and
  # a promotion head looks the same as a stack parent from here.
  # shortcut: the name list is a guess; read a repo setting if one appears.
  protected_path="repos/$repo/branches/$(jq -rn --arg b "$child_head" '$b | @uri')"
  protected="$(gh api "$protected_path" --jq .protected 2>/dev/null || echo true)"
  if [[ "$child_head" == "$default" || "$protected" != false ||
    "${child_head,,}" =~ ^(main|master|develop|development|dev|staging|stage|production|prod|release|releases?/.*)$ ]] ||
    grep -qxF -- "$child_head" <<<"$bases"; then
    echo "skipped: #$child long-lived head $child_head"
    continue
  fi
  # GitHub computes mergeable after a merge; null means not known yet.
  mergeable=null
  for _ in 1 2 3 4 5; do
    mergeable="$(gh api "repos/$repo/pulls/$child" --jq .mergeable)"
    [[ "$mergeable" == null ]] || break
    sleep "$wait_s"
  done
  if [[ "$mergeable" == null ]]; then
    echo "skipped: #$child unknown mergeable"
    continue
  fi
  if [[ "$mergeable" == false ]]; then
    echo "conflict: #$child"
    continue
  fi
  # Another session's active claim means it is reviewing this PR now. It is
  # read last, after the mergeable wait, so a claim made meanwhile counts.
  if ! bodies="$(gh api --paginate "repos/$repo/issues/$child/comments" --jq '[.[].body]')"; then
    echo "skipped: #$child claim unreadable"
    continue
  fi
  if ! claim="$(jq -rs --arg me "$me" 'add // [] | '"$claim_status" <<<"$bodies")"; then
    echo "skipped: #$child claim unreadable"
    continue
  fi
  if [[ "$claim" == other-active ]]; then
    echo "skipped: #$child claimed"
    continue
  fi
  if err="$(gh api -X PUT "repos/$repo/pulls/$child/update-branch" 2>&1 >/dev/null)"; then
    echo "updated: #$child"
  else
    echo "failed: #$child $(tr '\n' ' ' <<<"$err")"
  fi
done <<<"$rows"
echo "done: base $base"
