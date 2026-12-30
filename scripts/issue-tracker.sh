#!/usr/bin/env bash
# Run issue-creation's issue.sh. The one home of its install path here.
# Usage: issue-tracker.sh <issue.sh arguments>
# `centy <owner/repo>` exits 0 when the org keeps its issues in Centy, 1 when
# it has no <org>/.centy repository, and 3 on an error. issue.sh alone exits 1
# both for "not Centy" and for a failed check, so its 1 is confirmed with gh.
# A missing issue.sh exits 3.
run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
die() {
  echo "issue-tracker: $1. Run code: $run_code" >&2
  exit 3
}
ic=${REIN_ISSUE_CREATION:-$(readlink -f "$HOME/.config/rein/programs/npm/node_modules/issue-creation")}
[ -f "$ic/scripts/issue.sh" ] \
  || die "no $ic/scripts/issue.sh. Install an issue-creation release that ships it"
[ "${1:-}" = centy ] || exec sh "$ic/scripts/issue.sh" "$@"

sh "$ic/scripts/issue.sh" "$@"
rc=$?
[ "$rc" -eq 0 ] && exit 0
[ "$rc" -eq 1 ] || die "issue.sh centy ${2:-} exited $rc"
org="${2%%/*}"
if err="$(gh api "repos/$org/.centy" 2>&1 >/dev/null)"; then
  die "$org/.centy exists, but issue.sh cannot use its workspace"
fi
case "$err" in
  *"HTTP 404"*) exit 1 ;;
esac
die "cannot check for $org/.centy: ${err%%$'\n'*}"
