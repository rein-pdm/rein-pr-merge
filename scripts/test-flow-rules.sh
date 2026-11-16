#!/bin/sh
# Walk the merge flow with fixed answers and check where each walk ends.
cd "$(dirname "$0")/.." || exit 1
fail=0
SHA=0123456789abcdef0123456789abcdef01234567
T=track_points.tracker
GH="$T={\"jira_linked\":false,\"github_issues\":true}"
JIRA="$T={\"jira_linked\":true,\"github_issues\":false}"
NONE="$T={\"jira_linked\":false,\"github_issues\":false}"
NOT_ASKED="track_points.asked=false"

# expect <name> <text the output must hold> <rein step arguments...>
expect() {
  name=$1 want=$2
  shift 2
  out=$(rein step --root . --json --input pr=PR "$@" | tr '\n' ' ')
  case $out in
    *"$want"*) echo "ok   $name" ;;
    *) echo "FAIL $name: want '$want' in: $out"; fail=1 ;;
  esac
}

# never <name> <text it must not hold> <text it must hold> <rein step args>
never() {
  name=$1 bad=$2 want=$3
  shift 3
  out=$(rein step --root . --json --input pr=PR "$@" | tr '\n' ' ')
  case $out in
    *"$bad"*) echo "FAIL $name: holds '$bad': $out"; fail=1 ;;
    *"$want"*) echo "ok   $name" ;;
    *) echo "FAIL $name: want '$want' in: $out"; fail=1 ;;
  esac
}

# A stacked pull request never merges into its parent branch.
expect "stacked waits for the parent" 'ready, waits for the parent' \
  --entry main --answer main.stacked_on_open_pr=true
expect "not stacked checks the PR text first" '"key":"main.text"' \
  --entry main --answer main.stacked_on_open_pr=false
expect "matching PR text goes on to the tracker question" \
  '"key":"track_points.tracker"' \
  --entry main --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":false}' --answer "$NOT_ASKED"
expect "a stale PR text is edited before the merge" \
  'gh pr edit' --entry main --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":true}'
expect "an edited PR text goes on to track points" \
  '"key":"track_points.tracker"' \
  --entry main --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":true}' \
  --answer edit_pr_text.edited=true --answer "$NOT_ASKED"
expect "the merge points each child at the default branch" \
  'at the default branch, so that the delete' --entry main \
  --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$GH" --answer track_points/github_issue.tracked=true \
  --answer merge_commit.draft=false \
  --answer "merge_commit/merge.checked={\"sha\":\"$SHA\"}"

# Open review points go to one follow-up issue, not one per point.
expect "open points go to one follow-up issue" \
  'in one follow-up issue, never one issue per point' \
  --entry main --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$GH"

# A Jira-linked PR tracks its open points on the Jira ticket, never a
# GitHub issue, even in a repo that uses GitHub issues.
never "a Jira-linked PR defers to Jira, not a GitHub issue" \
  'one follow-up issue' 'on the Jira ticket of PR' \
  --entry track_points --answer "$NOT_ASKED" \
  --answer "$T={\"jira_linked\":true,\"github_issues\":true}"
expect "the Jira path reaches the draft check" '"key":"merge_commit.draft"' \
  --entry main --answer main.stacked_on_open_pr=false \
  --answer 'main.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$JIRA" --answer track_points/jira.tracked=true

# No tracker: an open point asks the owner, and opens no issue.
never "no tracker with an open point opens no issue" \
  'one follow-up issue' 'Where should these points be tracked' \
  --entry track_points --answer "$NOT_ASKED" --answer "$NONE" \
  --answer track_points/no_tracker.none_open=false \
  --answer 'track_points/no_tracker.open_points={"lines":"- L"}' \
  --answer track_points/no_tracker/ask_owner.released=true
expect "no tracker releases the claim before it asks the owner" \
  '"key":"track_points/no_tracker/ask_owner.released"' \
  --entry track_points --answer "$NOT_ASKED" --answer "$NONE" \
  --answer track_points/no_tracker.none_open=false \
  --answer 'track_points/no_tracker.open_points={"lines":"- L"}'
expect "no tracker with no open point goes on to the draft check" \
  '"key":"merge_commit.draft"' \
  --entry track_points --answer "$NOT_ASKED" --answer "$NONE" \
  --answer track_points/no_tracker.none_open=true

# Draft: the program asks the owner to mark it ready, and never marks it.
# It posts its ask and releases the claim before the owner question.
expect "draft: the ask is posted before the claim is released" \
  '"key":"merge_commit/ask_owner_ready.released"' \
  --entry merge_commit --answer merge_commit.draft=true \
  --answer merge_commit/ask_owner_ready.asked=true
expect "draft: the owner is asked to mark it ready" \
  'ready for the owner to mark ready' --entry merge_commit \
  --answer merge_commit.draft=true \
  --answer merge_commit/ask_owner_ready.asked=true \
  --answer merge_commit/ask_owner_ready.released=true
never "draft: the program never marks a draft ready" 'gh pr ready' \
  'ready for the owner to mark ready' --entry merge_commit \
  --answer merge_commit.draft=true \
  --answer merge_commit/ask_owner_ready.asked=true \
  --answer merge_commit/ask_owner_ready.released=true
never "draft: a draft never merges in the same run" 'merges only' \
  'ready for the owner to mark ready' --entry merge_commit \
  --answer merge_commit.draft=true \
  --answer merge_commit/ask_owner_ready.asked=true \
  --answer merge_commit/ask_owner_ready.released=true
expect "draft: an ask that is not posted ends skipped" \
  'could not be posted' --entry merge_commit/ask_owner_ready \
  --answer merge_commit/ask_owner_ready.asked=false

# Clean, not a draft: merge only the checked commit, through merge-gated.
expect "non-draft clean goes to merge-gated at the checked sha" \
  "scripts/merge-gated.sh" --entry merge_commit \
  --answer merge_commit.draft=false \
  --answer "merge_commit/merge.checked={\"sha\":\"$SHA\"}"
expect "non-draft clean merges only at the checked sha" \
  "$SHA. It merges only" --entry merge_commit \
  --answer merge_commit.draft=false \
  --answer "merge_commit/merge.checked={\"sha\":\"$SHA\"}"

# An asked draft with no change ends quietly: no second comment or question.
expect "an asked draft with no change ends quietly" \
  'nothing changed since. Post no tracker comment.' \
  --entry track_points --answer track_points.asked=true
never "an asked draft tracks no point again" 'Track them all' \
  'the owner was asked' --entry track_points --answer track_points.asked=true
expect "a draft not yet asked goes on to track its points" \
  '"key":"track_points.tracker"' \
  --entry track_points --answer track_points.asked=false

# An installed tool changes only with a new release, never from a path.
A=merge_commit/merge/after_merge
expect "no release changes no installed tool" \
  'Change no installed program or tool' --entry "$A" \
  --answer "$A.new_release=false"
expect "release installs by the documented release install" \
  'Use only the release install' --entry "$A" \
  --answer "$A.new_release=true"

exit $fail
