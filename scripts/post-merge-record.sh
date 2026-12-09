#!/usr/bin/env bash
# Post the merge record comment once. Before each post and each retry, check
# the PR for a record by its marker. A post that stored the comment but returned
# an error is then never posted again. Prints one JSON line {"state", "error"}:
# posted (this run posted it), recorded (the PR has the record), or failed.
# A body that is not this PR's merge record (first line 🤖 Merge record and a
# line "- PR: <pr-url>") is never posted: it fails with no post.
# Usage: post-merge-record.sh <pr-url | owner/repo#N> <body-file>
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
if ! pr="$("$here/pr-url.sh" "${1:-}")" || [[ ! -r "${2:-}" ]]; then
  echo "usage: post-merge-record.sh <pr-url | owner/repo#N> <body-file>" >&2
  exit 2
fi
body=$2
err="$(mktemp)"
trap 'rm -f "$err"' EXIT

# done_with STATE ERROR: print the result line and exit.
done_with() {
  jq -cn --arg s "$1" --arg e "$2" '{state: $s, error: $e}'
  exit $([[ "$1" == failed ]] && echo 1 || echo 0)
}

if [[ "$(head -n 1 "$body")" != "🤖 Merge record" ]] || ! grep -qxF -- "- PR: $pr" "$body"; then
  done_with failed "body is not the merge record of $pr"
fi

for _ in 1 2 3 4; do
  check="$(bash "$here/has-merge-record.sh" "$pr")"
  state="$(jq -r .state <<<"$check" 2>/dev/null)"
  case "$state" in
    recorded) done_with recorded - ;;
    missing) ;;
    *) done_with failed "$(jq -r '.error // "check failed"' <<<"$check" 2>/dev/null || echo "check failed")" ;;
  esac
  if gh pr comment "$pr" --body-file "$body" >/dev/null 2>"$err"; then
    done_with posted -
  fi
  # The post may have stored the comment, and a comment list can lag behind it:
  # wait a moment, then the next pass checks before it posts again.
  last="$(head -c 400 "$err" | tr '\n' ' ')"
  sleep "${PR_MERGE_RECHECK_SECONDS:-3}"
done
done_with failed "${last:-gh pr comment failed}"
