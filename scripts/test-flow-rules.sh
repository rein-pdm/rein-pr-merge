#!/bin/sh
# Walk the flow with fixed answers and check where each walk ends.
cd "$(dirname "$0")/.." || exit 1
fail=0
SHA=0123456789abcdef0123456789abcdef01234567
SYNC_OK='merge_commit/merge/merge_checked.sync={"result":"up_to_date","reason":"-"}'
BUMP_NONE='merge_commit/merge/merge_checked/bump_then_merge.bump={"result":"none","sha":"-","reason":"-"}'
# The answers of the track_points steps. A pull request with no Jira key, in a
# repo with no Jira project in its history or README, with GitHub issues on,
# takes the four answers of the no-key route together.
T=track_points.own
OWN_NONE="$T={\"jira_linked\":false,\"jira_key\":\"-\",\"known\":false}"
OWN_JIRA="$T={\"jira_linked\":true,\"jira_key\":\"PR-1\",\"known\":true}"
HIST_NONE="track_points/project.history={\"searched\":true,\"known\":false,\"key\":\"-\",\"count\":\"none\"}"
README_NONE="track_points/project.readme={\"read\":true,\"names_jira\":false,\"key\":\"-\",\"known\":false}"
ISSUES_ON="track_points/project.tracker={\"github_issues\":true,\"checked\":true}"
NO_ISSUES="track_points/project.tracker={\"github_issues\":false,\"checked\":true}"
UNREADABLE="track_points/project.tracker={\"github_issues\":false,\"checked\":false}"
GI=track_points/project/github_issue
GI_CHECK="$GI.check={\"read\":true,\"open\":true}"
GI_POINTS="$GI.points={\"place\":\"owner/repo\",\"body\":\"- L1 a.ts:1 link\"}"
GI_ISSUE="track_points/project/github_issue/create_issue.issue={\"created\":true,\"reused\":false,\"key\":\"owner/repo#7\",\"url\":\"https://github.com/owner/repo/issues/7\"}"
GI_LINK=track_points/project/github_issue/link_issue
GI_LINKED="$GI_LINK.linked={\"tracked\":true}"
# The found-issue step answers first: no open issue with the title or the source line.
GI_FOUND_NO="$GI.found={\"read\":true,\"found\":false,\"url\":\"-\"}"
# The link check answers before the post: a comment already there, or none.
GI_PRESENT="$GI_LINK.present={\"read\":true,\"present\":true}"
GI_ABSENT="$GI_LINK.present={\"read\":true,\"present\":false}"
# owner <ready_asked> <merge_untracked> [critical_open]: the typed answer of
# track_points.owner. critical_open defaults to false.
owner() {
  printf 'track_points.owner={"ready_asked":%s,"merge_untracked":%s,"critical_open":%s}' \
    "$1" "$2" "${3:-false}"
}
# No draft ask and no owner merge order: track_points reads its own key first.
NOT_ASKED=$(owner false false)
# The freeze answers of the merge_commit step: the base branch target, and a
# freeze that holds (CF_ON) or does not (CF_OFF).
CF_TARGET="merge_commit.target={\"repo\":\"owner/repo\",\"branch\":\"main\"}"
CF_OFF="merge_commit.freeze={\"frozen\":false,\"reason\":\"none\",\"until\":\"none\"}"
CF_ON="merge_commit.freeze={\"frozen\":true,\"reason\":\"release freeze\",\"until\":\"2026-11-20T18:00:00Z\"}"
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
# A stacked pull request never merges into its parent branch.
expect "stacked waits for the parent" 'skipped PR: waits for the parent' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=true
# A parent on a long-lived branch (default, develop, release/*) is no stack parent.
expect "a long-lived parent branch is not a stack parent" \
  'A long-lived head never counts: the default branch, develop, or release/*.' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true
# A child of a parent already merged is pointed at the default branch now.
expect "a merged parent points the child at the default branch now" \
  'If the parent is merged already, point' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true \
  --answer main/prepare.stacked_on_parent=true
expect "not stacked checks the PR text first" '"key":"main/prepare.text"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false
expect "matching PR text goes on to the tracker question" \
  '"key":"track_points.own"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED"
expect "the merge leaves the branch for the delete step" \
  'Do not delete the branch in the merge command: the next step deletes it' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true \
  --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' \
  --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer merge_commit.draft=false --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=false \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "merge_commit/merge/merge_checked.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false

# Open review points go to the PR's tracker. Only a repo that tracks its
# work in GitHub issues gets one follow-up issue per PR, not one per point.
expect "open points go to issue-creation for one follow-up issue" \
  'track_points/project/github_issue/create_issue.issue>@issue-creation/track_follow_ups/github' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" \
  --answer "$GI/create_issue.issue>@issue-creation/main.gap=false"
# A review point about the PR's own title or body is fixed on the PR with
# gh api PATCH, never tracked as an issue: after the merge the text is history.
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
both() {
  name=$1 one=$2 two=$3
  shift 3
  out=$(rein step --root . --json --input pr=PR "$@" | tr '\n' ' ')
  case $out in
    *"$one"*"$two"* | *"$two"*"$one"*) echo "ok   $name" ;;
    *) echo "FAIL $name: want '$one' and '$two' in: $out"; fail=1 ;;
  esac
}
# path_never <name> <text no step may hold> <entry> <answers...>: step the
# walk one answer at a time, and check the output of every step on the path.
# An error output fails too. <entry> may hold extra --input arguments.
path_never() {
  name=$1 bad=$2 entry=$3
  shift 3
  n=0
  while [ "$n" -le $# ]; do
    out=$(path_step "$n" "$@")
    case $out in
      *"$bad"* | *'"kind":"error"'*)
        echo "FAIL $name: holds '$bad' or an error: $out"; fail=1; return ;;
    esac
    n=$((n + 1))
  done
  echo "ok   $name"
}
# path_step <count> <answers...>: step $entry with the first <count> answers.
path_step() {
  k=$1
  shift
  i=0
  for a in "$@"; do
    [ "$i" -lt "$k" ] && set -- "$@" --answer "$a"
    i=$((i + 1))
  done
  shift "$i"
  # shellcheck disable=SC2086 # $entry may hold extra --input arguments
  rein step --root . --json --input pr=PR --entry $entry "$@"
}
never "a stale PR text is edited before the merge" 'open one' \
  'gh api -X PATCH repos/<owner>/<repo>/pulls/<number>' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":true}'
expect "an edited PR text goes on to track points" \
  '"key":"track_points.own"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":true}' \
  --answer edit_pr_text.edited=true --answer "$NOT_ASKED"

# An installed tool changes only with a new release, never from a path.
A=merge_commit/merge/after_merge
CPS_S="$A.copies={\"done\":true}"
# The update of the PRs on the same base starts detached after the copies.
KIDS="--answer $A.children>$A/update_base_children.run={\"started\":true} --answer $A.children={\"started\":true}"
# The promotion step answers after the update: no develop merge of a deployed
# service here, so no promotion is due.
PROMO_NONE="--answer $A.promoted>$A/promote_service.target={\"promote\":false,\"service\":\"-\",\"commit\":\"-\",\"infra_repo\":\"-\",\"reason\":\"none\"} --answer $A.promoted={\"handled\":true,\"promoted\":false,\"result\":\"-\"}"
KIDS="$KIDS $PROMO_NONE"
# The program-improvement start answers last, after the promotion. Here the
# repo is no rein program, so the script skips it. PRE_IMP has no answer for it.
PRE_IMP="$KIDS"
IMP="--answer $A.improved>$A/improve_program/improve_program.run={\"line\":\"skipped:\u0020not\u0020a\u0020rein\u0020program\"} --answer $A.improved={\"line\":\"skipped:\u0020not\u0020a\u0020rein\u0020program\"}"
KIDS="$KIDS $IMP"
RELN="$A.released>$A/release_claim.note={\"state\":\"missing\",\"error\":\"-\"}"
# The ticket step answers first: no Jira key, so the ticket does not move.
TK="$A.ticket={\"moved\":false,\"status\":\"-\"}"
# The worktree step answers next: it removed only the merged worktree.
WTR="$A.worktree>$A/remove_worktree.removed={\"line\":\"none\"}"
WT="$A.worktree={\"line\":\"none\"}"
# The merge record step answers once: posted true or false, after the post.
REC="$A.record={\"posted\":true}"
# The record check answers first: no record on the PR, so the post runs.
RECK="$A.record>$A/post_merge_record.check={\"state\":\"missing\",\"error\":\"-\"}"
expect "the worktree step removes only the merged branch's worktree" \
  'remove-merged-worktree.sh' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK"
expect "the worktree step forbids removing any other worktree" \
  'Remove no other' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK"
expect "no release changes no installed tool" \
  'Change no installed' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a new release is already installed by the release step" \
  'already installed this release' --entry "$A" --input line=- \
  --answer "$A.release=released" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
# The skipped and failed texts quote the release script's last line.
expect "a skipped release quotes its line in the copies text" \
  'instruction: [skipped: tag v1.2.3 exists]' --entry "$A" \
  --input 'line=skipped: tag v1.2.3 exists' \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a failed release quotes its line in the copies text" \
  'even when it asks to install: [failed: install exit 2]' --entry "$A" --input 'line=failed: install exit 2' \
  --answer "$A.release=failed" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
# The merge record comes first, right after the merge and before the ticket.
expect "the merge record step runs before the ticket step" \
  "\"key\":\"$A.record\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK"
expect "the record step calls post-merge-record.sh" \
  'post-merge-record.sh' --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK"
expect "the record step keeps the reasons off the command line" \
  'reasons on the command line' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK"
expect "a posted record goes on to the ticket step" \
  "\"key\":\"$A.ticket>$A/update_ticket.key\"" --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC"
never "a posted record is not asked again" "\"key\":\"$A.record\"" "\"key\":\"$A.ticket" \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" --answer "$REC"
expect "a failed record never stops the merge result" 'say so' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$CPS_S" $KIDS --answer "$RELN" \
  --answer "$A.record={\"posted\":false}" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "the copies step goes on to the detached update of the PRs on the base" \
  'update-base-children.sh' --entry "$A" --input line=- --answer "$A.release=skipped" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S"
expect "a failed start of the update never stops the merge result" 'say so' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" --answer "$CPS_S" \
  --answer "$RELN" \
  --answer "$A.record={\"posted\":false}" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$A.children>$A/update_base_children.run={\"started\":false}" \
  --answer "$A.children={\"started\":false}" $PROMO_NONE $IMP
# The promotion step runs after the update of the PRs on the base. A develop
# merge of a deployed service starts production-promotion; any other merge
# says no promotion and the merge stands.
PROMO_YES="--answer $A.promoted>$A/promote_service.target={\"promote\":true,\"service\":\"registry\",\"commit\":\"$SHA\",\"infra_repo\":\"o/infrastructure\",\"reason\":\"deployed\"}"
expect "a develop merge of a deployed service hands off to production-promotion" \
  "\"key\":\"$A.promoted>@production-promotion/main.dev\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" --answer "$A.children>$A/update_base_children.run={\"started\":true}" \
  --answer "$A.children={\"started\":true}" $PROMO_YES --answer "$A.released={\"released\":true,\"summary\":\"s\"}"
# The release branch answers before the promotion: its question comes first.
RN_EARLY="$A.released>$A/release_claim.note={\"state\":\"recorded\",\"error\":\"-\"}"
expect "the release question comes before the promotion question" \
  "\"key\":\"$A.released\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_EARLY"
never "the promotion is not asked before the release answers" \
  "\"key\":\"$A.promoted" "\"key\":\"$A.released\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_EARLY"
expect "any other merge says no production promotion" \
  'no production promotion for' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" --answer "$A.children>$A/update_base_children.run={\"started\":true}" \
  --answer "$A.children={\"started\":true}" \
  --answer "$A.promoted>$A/promote_service.target={\"promote\":false,\"service\":\"registry\",\"commit\":\"-\",\"infra_repo\":\"o/infrastructure\",\"reason\":\"not merged\"}" \
  --answer "$A.released>$A/release_claim.note={\"state\":\"unclaimed\",\"error\":\"-\"}" --answer "$A.released={\"released\":true,\"summary\":\"s\"}"
expect "a failed release is named in the final result" \
  'Release step answered failed' --entry "$A" --input line=- \
  --answer "$A.release=failed" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" --answer "$A.children>$A/update_base_children.run={\"started\":true}" \
  --answer "$A.children={\"started\":true}" \
  --answer "$A.promoted>$A/promote_service.target={\"promote\":false,\"service\":\"registry\",\"commit\":\"-\",\"infra_repo\":\"o/infrastructure\",\"reason\":\"not merged\"}" \
  --answer "$A.released>$A/release_claim.note={\"state\":\"unclaimed\",\"error\":\"-\"}" --answer "$A.released={\"released\":false,\"summary\":\"s\"}" --answer "$A.promoted={\"handled\":true,\"promoted\":false,\"result\":\"-\"}" $IMP
# A blocked promotion is reported in the final result; the merge stands.
expect "a blocked promotion is reported and the merge stands" \
  'result: Return: blocked: develop of registry' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" --answer "$A.children>$A/update_base_children.run={\"started\":true}" \
  --answer "$A.children={\"started\":true}" --answer "$A.released={\"released\":true,\"summary\":\"s\"}" \
  --answer "$A.promoted={\"handled\":true,\"promoted\":false,\"result\":\"Return: blocked: develop of registry does not hold $SHA.\"}" $IMP
RN_OK="$A.released>$A/release_claim.note={\"state\":\"recorded\",\"error\":\"-\"}"
# The program-improvement start is asked after the promotion, and its line is
# named in the merge result. A started run and a skip both leave the merge.
expect "the program-improvement start is asked after the promotion" \
  "\"key\":\"$A.improved>$A/improve_program/improve_program.run\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $PRE_IMP --answer "$RN_OK" --answer "$A.released={\"released\":true,\"summary\":\"s\"}"
never "the program-improvement start is not asked before the promotion" \
  "\"key\":\"$A.improved" "\"key\":\"$A.promoted" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" --answer "$A.children>$A/update_base_children.run={\"started\":true}" \
  --answer "$A.children={\"started\":true}" --answer "$RN_OK" --answer "$A.released={\"released\":true,\"summary\":\"s\"}"
expect "a skipped program-improvement start is named in the merge result" \
  'Program improvement: skipped: not a rein program.' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $KIDS --answer "$RN_OK" --answer "$A.released={\"released\":true,\"summary\":\"s\"}"
expect "a started program-improvement run never stops the merge result" \
  'Program improvement: started: log /tmp/pi.1.' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $PRE_IMP --answer "$RN_OK" --answer "$A.released={\"released\":true,\"summary\":\"s\"}" \
  --answer "$A.improved>$A/improve_program/improve_program.run={\"line\":\"started:\u0020log\u0020/tmp/pi.1\"}" \
  --answer "$A.improved={\"line\":\"started:\u0020log\u0020/tmp/pi.1\"}"
# Ticket walks: no key skips; a key with a fitting transition moves; an
# open sibling PR does not move; no fitting transition comments and stops.
U=merge_commit/merge/after_merge/update_ticket
MOVE=$U/move
expect "no key skips the ticket: no ticket" 'Return: no ticket' \
  --entry $U --answer "$U.key={\"found\":false,\"key\":\"-\"}"
expect "a key with a fitting transition moves the ticket" \
  'merged as' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" \
  --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}" --answer "$MOVE/run_move.transition={\"fits\":true,\"id\":\"31\",\"name\":\"Ready for QA\"}" \
  --answer "$MOVE/run_move.moved={\"moved\":true,\"status\":\"Ready for QA\"}"
expect "an open sibling PR does not move the ticket" \
  'Do not move ABC-1' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":true,\"links\":\"https://x/1\"}" \
  --answer "$U/note_open.check={\"state\":\"missing\",\"error\":\"-\"}"
never "an open sibling PR posts no merged comment" 'merged as' \
  'Do not move ABC-1' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":true,\"links\":\"https://x/1\"}" \
  --answer "$U/note_open.check={\"state\":\"missing\",\"error\":\"-\"}"
expect "no fitting transition comments and stops" 'no fitting transition' \
  --answer "$MOVE/note_no_transition.check={\"state\":\"missing\",\"error\":\"-\"}" --entry $U --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" \
  --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}" --answer "$MOVE/run_move.transition={\"fits\":false,\"id\":\"-\",\"name\":\"-\"}"
expect "post rule: merge PR text replies" "$RULE" \
  --entry edit_pr_text
expect "post rule: no open point comment" "$RULE" \
  --entry track_points/project/no_tracker
expect "post rule: Jira link comment" "$RULE" \
  --entry track_points/jira --input key=K
expect "post rule: issue link comment" "$RULE" \
  --entry track_points/project/github_issue
# The GitHub route: the open points, then the one follow-up issue that
# issue-creation creates or reuses, then the comment that links it.
GI_NONE="$GI.check={\"read\":true,\"open\":false}"
GI_NOT_ISSUE="track_points/project/github_issue/create_issue.issue={\"created\":false,\"reused\":false,\"key\":\"-\",\"url\":\"-\"}"
GI_NOT_LINKED="$GI_LINK.linked={\"tracked\":false}"
expect "the link check names the issue from issue-creation" \
  'link-comment.sh\" PR https://github.com/owner/repo/issues/7' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE"
expect "an absent link comment posts the issue url once" \
  'https://github.com/owner/repo/issues/7. Start it' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" \
  --answer "$GI_ABSENT"
expect "a link comment already present goes on to the merge" \
  '"key":"merge_commit.draft"' --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" \
  --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_PRESENT"
never "a link comment already present is not posted again" \
  "\"key\":\"$GI_LINK.linked\"" '"key":"merge_commit.draft"' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" \
  --answer "$GI_PRESENT"
expect "a linked issue reaches the merge" '"key":"merge_commit.draft"' \
  --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED"
expect "no open point is noted, not made into an issue" \
  '"key":"track_points/project/note_no_points.noted"' --entry $GI \
  --answer "$GI_NONE"
never "no open point never reaches issue-creation" '@issue-creation' \
  '"key":"track_points/project/note_no_points.noted"' --entry $GI \
  --answer "$GI_NONE"
expect "an issue neither created nor reused ends skipped" \
  'tracked in one follow-up issue.' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_NOT_ISSUE"
never "an issue neither created nor reused never posts the link" \
  "\"key\":\"$GI_LINK.linked\"" 'tracked in one follow-up issue.' \
  --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_NOT_ISSUE"
expect "a link comment not posted ends skipped" \
  'tracked in one follow-up issue.' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_NOT_LINKED"
expect "a no-point comment not posted ends skipped" 'was not posted' \
  --entry $GI --answer "$GI_NONE" \
  --answer 'track_points/project/note_no_points.noted={"tracked":false}'
# An open issue found by its title or source line takes the points as
# checklist lines, and no new issue is made. A failed add skips the pull request.
ADD=track_points/project/github_issue/add_existing
# An open-points check that cannot be read skips the PR: no look-up, no issue.
GI_UNREAD="$GI.check={\"read\":false,\"open\":false}"
expect "an unreadable open-points check skips the PR, never files an issue" \
  'its open review points are unknown' --entry $GI --answer "$GI_UNREAD"
never "an unreadable open-points check never reaches issue-creation" '@issue-creation' \
  'are unknown' --entry $GI --answer "$GI_UNREAD"
never "an unreadable open-points check never reaches the follow-up look-up" \
  'follow-up-issue.sh' 'are unknown' --entry $GI --answer "$GI_UNREAD"
GI_FOUND_FAIL="$GI.found={\"read\":false,\"found\":false,\"url\":\"-\"}"
expect "a failed follow-up lookup skips the PR, never opens a second issue" \
  'could not be looked' --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_FAIL"
GI_FOUND="$GI.found={\"read\":true,\"found\":true,\"url\":\"https://github.com/owner/repo/issues/9\"}"
ADDED="$ADD.added={\"added\":true}"
NOT_ADDED="$ADD.added={\"added\":false}"
expect "an issue found by its title or source line is added to" \
  "\"key\":\"$ADD.added\"" --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND"
never "an issue found by its link never reaches issue-creation" '@issue-creation' \
  "\"key\":\"$ADD.added\"" --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND"
expect "the add step names the found issue in its updated line" \
  'updated https://github.com/owner/repo/issues/9' --entry $GI \
  --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND"
expect "an added found issue goes on to the link check" \
  "\"key\":\"$GI_LINK.present\"" --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" \
  --answer "$GI_FOUND" --answer "$ADDED"
expect "a found issue whose points are not added ends skipped" \
  'tracked in one follow-up issue.' --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" \
  --answer "$GI_FOUND" --answer "$NOT_ADDED"

# The points leave out bot comments and any line that links the follow-up
# issue. The add step drops every line that holds the issue url first.
expect "the points step leaves out bot comments and self links" \
  'but keep the points of reviews, also an' --entry $GI --answer "$GI_CHECK"
expect "the add step drops every line that links the found issue" \
  'awk -v u=\"https://github.com/owner/repo/issues/9\"' \
  --entry $GI --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND"

# A Jira-linked PR tracks its open points on the Jira ticket, never a
# GitHub issue, even in a repo that uses GitHub issues.
never "a Jira-linked PR defers to Jira, not a GitHub issue" \
  'track_points/project/github_issue' 'on the Jira ticket PR-1' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_JIRA"
NT=track_points/project/no_tracker
NT_OPEN="$NT.check={\"read\":true,\"open\":true}"
NT_NONE="$NT.check={\"read\":true,\"open\":false}"
NT_UNREAD="$NT.check={\"read\":false,\"open\":false}"
# The tracker read checks the repository's GitHub issues with gh api.
expect "the tracker read checks has_issues with gh api" \
  'gh api repos/<owner>/<repo> --jq .has_issues' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_NONE" \
  --answer "$README_NONE"
# Issues off and no Jira: the no-tracker check runs, and no owner is asked.
expect "issues off with no Jira goes to the no-tracker check" \
  "\"key\":\"$NT.check\"" --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$NO_ISSUES"
never "no tracker with an open point opens no issue, asks no owner" \
  'Asked owner where to track' 'it has open review points, and' \
  --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$NO_ISSUES" --answer "$NT_OPEN" \
  --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" \
  --answer $NT/list_points.listed=true \
  --answer $NT/list_points.released=true
never "no path asks the owner where to track the points" \
  'Where should these points be tracked' 'it has open review points, and' \
  --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$NO_ISSUES" --answer "$NT_OPEN" \
  --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" \
  --answer $NT/list_points.listed=true \
  --answer $NT/list_points.released=true
expect "open points are listed on the PR in one comment" \
  'Open review points, not tracked' --entry $NT \
  --answer "$NT_OPEN" --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}"
expect "a listed set of open points ends skipped, claim released" \
  'it has open review points, and' --entry $NT \
  --answer "$NT_OPEN" --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" \
  --answer $NT/list_points.listed=true \
  --answer $NT/list_points.released=true
expect "empty open points end skipped" 'could not be read' \
  --entry $NT --answer "$NT_OPEN" \
  --answer "$NT.open_points={\"any\":false,\"lines\":\"-\"}"
expect "a failed claim release on the list path ends skipped" \
  'could not be released' --entry $NT --answer "$NT_OPEN" \
  --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" --answer $NT/list_points.listed=true \
  --answer $NT/list_points.released=false
expect "an owner merge order wins over a draft ask" \
  '"key":"merge_commit.draft"' --entry track_points --answer "$(owner true true)"
expect "a Jira-linked PR goes to Jira with no repo setting read" \
  'on the Jira ticket PR-1' --entry track_points --answer "$(owner false false)" \
  --answer "$OWN_JIRA"
expect "an unreadable GitHub issues setting ends skipped" \
  'GitHub issues setting' --entry track_points --answer "$(owner false false)" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" \
  --answer "$UNREADABLE"
expect "open points not listed end skipped" 'could not be listed' \
  --entry $NT --answer "$NT_OPEN" \
  --answer "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" --answer $NT/list_points.listed=false
path_never "the no-tracker list never runs the merge, at any step" \
  'merge-gated.sh' \
  "$NT" "$NT_OPEN" "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" \
  "$NT/list_points.listed=true" "$NT/list_points.released=true"
path_never "the no-tracker list never marks a PR ready, at any step" \
  'gh pr ready' \
  "$NT" "$NT_OPEN" "$NT.open_points={\"any\":true,\"lines\":\"- L\"}" \
  "$NT/list_points.listed=true" "$NT/list_points.released=true"
# The owner's comment counts only when its author is the owner login, not a
# bot post, and it comes after the latest review. The walks check each route.
TP=track_points
both "the owner's comment is by the owner login, not a bot post" \
  'owner comment has that author' 'starts with neither 🤖 nor 🧭' --entry $TP
expect "an owner's merge without tracking goes on to the draft check" \
  '"key":"merge_commit.draft"' --entry $TP \
  --answer "$(owner false true)"
expect "no owner merge order goes on to the tracker read" \
  "\"key\":\"$TP.own\"" --entry $TP \
  --answer "$(owner false false)"
# An open critical review point blocks the merge before any tracker branch,
# so the Jira and GitHub-issue branches cannot merge past it (#22).
expect "an open critical point ends skipped" 'skipped PR: a critical review' \
  --entry $TP --answer "$(owner false false true)"
path_never "an open critical point never reads the tracker" "\"key\":\"$TP.own\"" \
  "$TP" "$(owner false false true)"
path_never "an open critical point never runs merge-gated.sh" 'merge-gated.sh' \
  "$TP" "$(owner false false true)"
path_never "an open critical point never runs gh pr merge" 'gh pr merge' \
  "$TP" "$(owner false false true)"
# An owner merge order does not pass an open critical point (#22).
expect "an owner merge order with an open critical point ends skipped" \
  'skipped PR: a critical review' --entry $TP --answer "$(owner false true true)"
path_never "an owner merge order with an open critical point never merges" 'merge-gated.sh' \
  "$TP" "$(owner false true true)"
expect "no tracker with no open point goes on to the draft check" \
  '"key":"merge_commit.draft"' \
  --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" \
  --answer "$NO_ISSUES" \
  --answer "$NT_NONE"
# An open-points check that cannot be read ends skipped: no merge, no none-open note.
expect "an unreadable open-points check ends skipped, claim released" \
  'skipped PR: its open review points' --entry $NT --answer "$NT_UNREAD"
path_never "an unreadable open-points check never merges" 'merge-gated.sh' \
  "$NT" "$NT_UNREAD"

# A draft with an owner-level item waits for the owner. The ask posts its
# comment and releases the claim before the owner question. This path never
# marks the draft ready, and never merges it. After the owner marks it ready,
# the next run finds it not a draft and merges it at the checked sha.
R=merge_commit
OWNER="$R.owner_must_know=true"
NO_OWNER="$R.owner_must_know=false"
DRAFT_YES="$R.draft=true"
DRAFT_NO="$R.draft=false"
MR=$R/make_ready
expect "a draft with an owner-level item asks the owner" \
  'ready for the owner to mark ready' --entry $R --answer "$DRAFT_YES" \
  --answer "$OWNER" \
  --answer $R/ask_owner_ready.asked=true \
  --answer $R/ask_owner_ready.released=true
path_never "the owner-level ask never marks a draft ready, at any step" \
  'gh pr ready' \
  $R "$DRAFT_YES" "$OWNER" "$R/ask_owner_ready.asked=true" \
  "$R/ask_owner_ready.released=true"
expect "a draft ask ends as asked" 'asked PR:' --entry $R \
  --answer "$DRAFT_YES" --answer "$OWNER" \
  --answer $R/ask_owner_ready.asked=true \
  --answer $R/ask_owner_ready.released=true
never "a draft never merges in the same run" 'It merges only' \
  'ready for the owner to mark ready' --entry $R --answer "$DRAFT_YES" \
  --answer "$OWNER" \
  --answer $R/ask_owner_ready.asked=true \
  --answer $R/ask_owner_ready.released=true
# A draft with no owner-level item goes to make_ready: it marks the draft
# ready, requests its reviewers, posts the ready note, then releases the claim.
# It returns readied and never merges in the same run.
expect "a draft with no owner-level item goes to make_ready" \
  'Run gh pr ready PR' --entry $R --answer "$DRAFT_YES" --answer "$NO_OWNER"
expect "make_ready requests reviewers from CODEOWNERS first" 'CODEOWNERS' \
  --entry $R --answer "$DRAFT_YES" --answer "$NO_OWNER" \
  --answer $MR.readied=true
expect "make_ready posts the ready note after the reviewers" \
  '"key":"merge_commit/make_ready.noted"' --entry $R \
  --answer "$DRAFT_YES" --answer "$NO_OWNER" --answer $MR.readied=true
expect "make_ready releases the claim, then returns readied" \
  'readied PR:' --entry $R --answer "$DRAFT_YES" \
  --answer "$NO_OWNER" --answer $MR.readied=true \
  --answer $MR.noted=true --answer $MR.released=true
expect "make_ready that cannot mark the draft ready ends skipped" \
  'it could not be marked' --entry $R --answer "$DRAFT_YES" \
  --answer "$NO_OWNER" --answer $MR.readied=false
path_never "make_ready never merges in the same run, at any step" \
  'merge-gated.sh' \
  $R "$DRAFT_YES" "$NO_OWNER" "$MR.readied=true" "$MR.noted=true" \
  "$MR.released=true"
# A draft by another author that the user did not ask to merge never reaches
# the draft check, so make_ready never marks it ready.
path_never "another author's draft not asked never reaches make_ready" \
  'gh pr ready' \
  main "author_gate.own_pr=false" "author_gate.merge_asked=false" "author_gate.trusted_author=false" "$DRAFT_YES" \
  "$NO_OWNER" "$MR.readied=true"
# A draft by a trusted author goes through the same checks as the agent's own,
# so it reaches make_ready and is marked ready.
expect "a draft by a trusted author reaches make_ready" \
  'Run gh pr ready PR' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' \
  --answer author_gate.own_pr=false --answer author_gate.merge_asked=false \
  --answer author_gate.trusted_author=true \
  --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer "$DRAFT_YES" --answer "$NO_OWNER"
expect "a non-draft goes to merge" '"key":"merge_commit/merge/merge_checked.sync"' \
  --entry $R --answer "$DRAFT_NO" \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer $R/merge/merge_checked.merge_after=false
both "the draft posts its ask before it releases the claim" \
  "\"key\":\"$R/ask_owner_ready.released\"" 'post a comment, 🤖 Released by' \
  --entry $R/ask_owner_ready --answer $R/ask_owner_ready.asked=true
expect "a draft whose ask is not posted ends skipped, no owner question" \
  'could not be posted' --entry $R/ask_owner_ready \
  --answer $R/ask_owner_ready.asked=false
expect "a non-draft after the owner's mark merges at the checked sha" \
  "merge-gated.sh\\\" \\\"PR\\\" $SHA" --entry $R \
  --answer "$DRAFT_NO" \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer $R/merge/merge_checked.merge_after=false \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$R/merge/merge_checked.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false
expect "the merge command names the agent and model" \
  "PR_MERGE_AGENT=<agent> PR_MERGE_MODEL=<model>" --entry $R \
  --answer "$DRAFT_NO" \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer $R/merge/merge_checked.merge_after=false \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$R/merge/merge_checked.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false
expect "the Jira path reaches the draft check" "\"key\":\"$R.draft\"" \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_JIRA" --answer track_points/jira.tracked=true

# A draft already asked on its current head ends quietly: no tracker comment
# again, and no second question.
never "an asked draft tracks no point again" 'Track them all' \
  'Post no tracker comment.' --entry $TP \
  --answer "$(owner true false)"
expect "the owner read looks for the draft ask marker" \
  'Asked owner to mark it' --entry $TP
expect "a draft not yet asked goes on to track its points" \
  "\"key\":\"$TP.own\"" --entry $TP --answer "$NOT_ASKED"

# The project tracker. A pull request with its own Jira key goes to Jira and
# reads no history. Without one, three of the last 10 merged pull requests, or
# the README, name a Jira project: that project gets one Jira ticket. The
# ticket is found or created by issue-creation, never by this step.
P=track_points/project
CT=$P/create_ticket
HIST_GD="$P.history={\"searched\":true,\"known\":true,\"key\":\"GD\",\"count\":\"three_or_more\"}"
HIST_TWO="$P.history={\"searched\":true,\"known\":true,\"key\":\"GD\",\"count\":\"one_or_two\"}"
README_GD="$P.readme={\"read\":true,\"names_jira\":true,\"key\":\"GD\",\"known\":true}"
POINTS_ON="$CT.points={\"open\":true,\"body\":\"- L1 a.ts:1 link\"}"
POINTS_OFF="$CT.points={\"open\":false,\"body\":\"-\"}"
EXISTS="$CT.issue={\"created\":false,\"reused\":true,\"key\":\"GD-9\",\"url\":\"https://x/GD-9\"}"
CREATED="$CT.issue={\"created\":true,\"reused\":false,\"key\":\"GD-10\",\"url\":\"https://x/GD-10\"}"
NOT_CREATED="$CT.issue={\"created\":false,\"reused\":false,\"key\":\"-\",\"url\":\"-\"}"
never "a PR key reads no project history" '"key":"track_points/project.history"' \
  'on the Jira ticket PR-1' --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_JIRA"
expect "no PR key asks the repo's project history" \
  '"key":"track_points/project.history"' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE"
expect "three of the last 10 with one project reads the points first" \
  "\"key\":\"$CT.points\"" --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_GD"
never "three of the last 10 never reads the README" \
  '"key":"track_points/project.readme"' "\"key\":\"$CT.points\"" \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$HIST_GD"
expect "fewer than three of the last 10 asks the README" \
  '"key":"track_points/project.readme"' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_TWO"
expect "a README that names a Jira project reads the points first" \
  "\"key\":\"$CT.points\"" --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_GD"
expect "no Jira project in the history or README goes to the issues check" \
  '"key":"track_points/project.tracker"' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_NONE" \
  --answer "$README_NONE"
expect "open points go to issue-creation, which searches the project" \
  "\"key\":\"$CT.issue>@issue-creation/track_follow_ups/jira.search\"" \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$HIST_GD" --answer "$POINTS_ON" \
  --answer "$CT.issue>@issue-creation/main.gap=false"
expect "an existing ticket of the project takes the points" \
  'on the Jira ticket GD-9' --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_GD" --answer "$POINTS_ON" \
  --answer "$EXISTS"
expect "a created ticket takes the points" \
  'on the Jira ticket GD-10' --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_GD" --answer "$POINTS_ON" \
  --answer "$CREATED"
expect "a ticket that cannot be created ends skipped, no merge" \
  'no Jira ticket could be created' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_GD" \
  --answer "$POINTS_ON" --answer "$NOT_CREATED"
never "a created ticket never opens a GitHub issue" \
  'track_points/project/github_issue' 'on the Jira ticket GD-10' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$HIST_GD" --answer "$POINTS_ON" --answer "$CREATED"
path_never "the ticket path never opens a GitHub issue, at any step" \
  'track_points/project/github_issue' track_points "$NOT_ASKED" "$OWN_NONE" \
  "$HIST_GD" "$POINTS_ON" "$CREATED" "track_points/jira.tracked=true"
# A failed Jira search: issue-creation refuses and creates nothing, so this
# step creates no ticket and skips the project.
never "a failed Jira search never asks for a new ticket" \
  '@issue-creation/track_follow_ups/jira/create' 'no Jira ticket could be created' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$HIST_GD" --answer "$POINTS_ON" \
  --answer "$CT.issue>@issue-creation/track_follow_ups/jira.search={\"searched\":false,\"found\":false,\"key\":\"-\",\"url\":\"-\",\"known\":false}" \
  --answer "$NOT_CREATED"
never "a Jira route with no open point creates no ticket" '@issue-creation' \
  'track_points/project/note_no_points.noted' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_GD" \
  --answer "$POINTS_OFF"

# Failed reads and missing keys never route a pull request to a tracker: each
# ends skipped and not merged, and the walk never reaches the next route.
UNSEARCHED_HIST="$P.history={\"searched\":false,\"known\":false,\"key\":\"-\",\"count\":\"none\"}"
UNREAD_README="$P.readme={\"read\":false,\"names_jira\":false,\"key\":\"-\",\"known\":false}"
NOKEY_HIST="$P.history={\"searched\":true,\"known\":false,\"key\":\"-\",\"count\":\"three_or_more\"}"
expect "a failed merged-PR history read ends skipped, no route" \
  'its history could not be read' --entry track_points --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$UNSEARCHED_HIST"
never "a failed history read never reads the README or opens a ticket" \
  '"key":"track_points/project.readme"' 'its history could not be read' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$UNSEARCHED_HIST"
expect "a failed README read ends skipped, no route" \
  'its README could not be read' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_NONE" \
  --answer "$UNREAD_README"
never "a failed README read never reaches the issues check" \
  '"key":"track_points/project.tracker"' 'could not be read' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$HIST_NONE" --answer "$UNREAD_README"
never "a history key of - never opens a ticket, it falls through to the README" \
  "\"key\":\"$CT.points\"" '"key":"track_points/project.readme"' \
  --entry track_points --answer "$NOT_ASKED" --answer "$OWN_NONE" \
  --answer "$NOKEY_HIST"

# key, or a key of -, never reaches jira, and a missing CONTRIBUTING (404) is
# absent content, not a failed read.
expect "a jira_linked token that is no key goes on to the project route" \
  '"key":"track_points/project.history"' --entry track_points \
  --answer "$NOT_ASKED" \
  --answer "$T={\"jira_linked\":true,\"jira_key\":\"-\",\"known\":false}"
never "a jira_linked key of - never reaches the Jira link" 'on the Jira ticket -' \
  'track_points/project.history' --entry track_points --answer "$NOT_ASKED" \
  --answer "$T={\"jira_linked\":true,\"jira_key\":\"-\",\"known\":false}"
expect "the own-key prompt excludes UTF-8 and HTTP-2 tokens" 'Exclude tokens such as UTF-8' \
  --entry track_points --answer "$NOT_ASKED"
expect "the history prompt excludes UTF-8 and HTTP-2 tokens" 'Exclude tokens such as UTF-8' \
  --entry track_points/project
expect "a missing CONTRIBUTING (404) is absent content, not an error" \
  'absent content' --entry track_points/project --answer "$HIST_NONE"

# A key named only in passing in the README (a changelog line, an example, one
# ticket link) is not a Jira project: the repo still goes to its GitHub issues.
README_PASS="$P.readme={\"read\":true,\"names_jira\":false,\"key\":\"GD\",\"known\":true}"
expect "a README key named in passing goes to the GitHub issues check" \
  '"key":"track_points/project.tracker"' --entry track_points \
  --answer "$NOT_ASKED" --answer "$OWN_NONE" --answer "$HIST_NONE" \
  --answer "$README_PASS"
expect "the README rule says a passing key is no" 'A key in passing' \
  --entry track_points/project --answer "$HIST_NONE"

# The stacked criterion is in the request text the agent reads: a base that
# is the head of another OPEN pull request, or of a MERGED one that is not the
# default branch. scripts/sabotage-stacked-criterion.sh removes each clause.
# Only the instruction field counts: the response description is the code
# comment, and the agent does not read it as its task.
instr=$(rein step --root . --json --input pr=PR --entry main/prepare |
  sed 's/.*"instruction":"\([^"]*\)".*/\1/')
case $instr in
  *"head branch of another pull request that is"*)
    echo "ok   the stacked request names the open-PR criterion" ;;
  *) echo "FAIL the stacked request names the open-PR criterion"; fail=1 ;;
esac
case $instr in
  *"OPEN, or that is MERGED and whose head branch is not the default branch."*)
    echo "ok   the stacked request names the merged-parent criterion" ;;
  *) echo "FAIL the stacked request names the merged-parent criterion"; fail=1 ;;
esac
case $instr in
  *"--state all --limit 1000"*)
    echo "ok   the stacked request checks pull requests in every state" ;;
  *) echo "FAIL the stacked request checks pull requests in every state"; fail=1 ;;
esac

# The release outcome goes straight to the after-merge steps: a released
# outcome installs nothing new, and every outcome is typed.
M=merge_commit/merge/merge_checked
MO=$M/merge_once
MERGED="$MO.result={\"merged\":true,\"reason\":\"merged\",\"refused\":false,\"evidence\":\"-\"}"
# The branch step runs right after a merge, before the release question. Its
# answer is recorded only, so every outcome goes on to the release question.
BR="$MO.branch={\"outcome\":\"deleted\"}"
expect "a merge first runs the branch step" \
  "\"key\":\"$MO.branch\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false"
expect "the branch step names the script and its two lines" \
  '$P/scripts/delete-merged-branch.sh' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false"
expect "a refused permission on the branch step answers failed, no retry" \
  'answer failed' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false"
RL_DONE="$MO.release>$MO/release_program.done={\"outcome\":\"released\",\"line\":\"-\"}"
RL="$MO.release={\"outcome\":\"released\",\"line\":\"-\"}"
# A released outcome runs the pin step first. Its answer is recorded only.
PIN_KEY="$MO.release>$MO/release_program/pin_readme.pin"
PIN="$PIN_KEY={\"line\":\"opened https://github.com/o/r/pull/9\"}"
# The release check follows the pin step; its answer is recorded only.
VER_KEY="$MO.release>$MO/release_program/pin_readme/verify_release.check"
VER="$VER_KEY={\"line\":\"verified\"}"
# The Cargo.toml answer comes before the check: a crate is checked when yes.
CARGO_KEY="$MO.release>$MO/release_program/pin_readme/verify_release.cargo"
CARGO="$CARGO_KEY={\"has\":\"yes\"}"
# The release step runs right after the branch step, before the release
# question, and its answer is recorded only: each outcome goes on to it.
expect "the branch step is followed by the release step" \
  "\"key\":\"$MO.release>$MO/release_program.done\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
expect "the release step names each broken caller line in the result" \
  'caller broken: or caller check failed: in your result' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
expect "the release return names each caller broken or check failed line" \
  'Name each caller broken: and caller check failed: line the script' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$MO.release>$MO/release_program.done={\"outcome\":\"skipped\",\"line\":\"skipped: tag v1.2.3 exists\"}"
expect "the release step names the script and its two lines" \
  '$P/scripts/release-rein-program.sh' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
expect "the release step reads the last line the script prints" \
  'LAST line the script prints' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
# The install and the caller checks can outlast the 120 s tool default, so the
# release lines get a 10 minute command timeout. The JSON holds each line break
# as \n, which sed turns into a space before the sentence is searched for.
out=$(rein step --root . --json --input pr=PR --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" \
  --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" | sed 's/\\n/ /g')
case $out in
  *'Run these two lines with a command timeout of at least 10 minutes (600000 ms in a Bash tool), and nothing else:'*)
    echo "ok   the release step sets a 10 minute command timeout" ;;
  *) echo "FAIL the release step sets no 10 minute command timeout: $out"; fail=1 ;;
esac
for outcome in deleted skipped failed; do
  expect "a $outcome branch step is followed by the release step" \
    "\"key\":\"$MO.release>$MO/release_program.done\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" \
    --answer "$MO.branch={\"outcome\":\"$outcome\"}"
done
# The branch step is asked once: after a deleted answer, the release step
# follows and the branch key is never asked again.
never "a deleted branch is asked once, the release step follows" "\"key\":\"$MO.branch\"" 'merge_once/release_program' \
  --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
# A gone branch: the script prints deleted: already gone, so the step answers
# deleted and never runs the script again.
expect "a gone branch is answered deleted, never run again" \
  'Answer deleted for it, and do not run it again' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false"
REC_FIRST="merge_commit/merge/after_merge.record>merge_commit/merge/after_merge/post_merge_record.check"
# Only a released outcome runs the pin step, so only its walk answers $PIN.
expect "a released release step goes to the merge record check first" \
  "\"key\":\"$REC_FIRST\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$MO.release>$MO/release_program.done={\"outcome\":\"released\",\"line\":\"-\"}" \
  --answer "$PIN" --answer "$VER" --answer "$CARGO" --answer "$MO.release={\"outcome\":\"released\",\"line\":\"-\"}"
for rel in skipped failed; do
  expect "a $rel release step goes to the merge record check first" \
    "\"key\":\"$REC_FIRST\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
    --answer "$MO.release>$MO/release_program.done={\"outcome\":\"$rel\",\"line\":\"-\"}" \
    --answer "$MO.release={\"outcome\":\"$rel\",\"line\":\"-\"}"
done
expect "a released outcome makes the new release in the after-merge copies" \
  'merged, with a new release' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$RL_DONE" --answer "$PIN" --answer "$VER" --answer "$CARGO" --answer "$RL" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a released program is already installed by the release step" \
  'already installed this release' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$RL_DONE" --answer "$PIN" --answer "$VER" --answer "$CARGO" --answer "$RL" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
for rel in skipped failed; do
  expect "a $rel release changes no installed tool" \
    'Change no installed' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
    --answer "$MO.release>$MO/release_program.done={\"outcome\":\"$rel\",\"line\":\"-\"}" \
    --answer "$MO.release={\"outcome\":\"$rel\",\"line\":\"-\"}" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
done
# The pin step runs after a released release only. Its script and tag are named.
expect "a released release runs the pin step" \
  "\"key\":\"$PIN_KEY\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$RL_DONE"
expect "the pin step names the pin script" \
  '$P/scripts/pin-readme.sh' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$RL_DONE"
# The release check follows the pin step, runs the verify script, and a gap
# is a warning: the result still says the merge stands.
expect "the pin step is followed by the Cargo.toml check" \
  "\"key\":\"$CARGO_KEY\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$RL_DONE" --answer "$PIN"
expect "a Cargo.toml that exists is followed by the release check" \
  "\"key\":\"$VER_KEY\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$RL_DONE" --answer "$PIN" --answer "$CARGO"
# A repo with no Cargo.toml skips the crate check: no verify step is asked.
never "a repo with no Cargo.toml asks no release check" "\"key\":\"$VER_KEY\"" "no crate of" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$RL_DONE" --answer "$PIN" --answer "$CARGO_KEY={\"has\":\"no\"}"
expect "the release check names the verify script" \
  'verify-release.sh' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$RL_DONE" --answer "$PIN" --answer "$CARGO"
expect "a gap is a warning and the merge stands" \
  'The merge stands' --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" --answer "$RL_DONE" --answer "$PIN" \
  --answer "$VER_KEY={\"line\":\"gap: no crates.io readme for rein 0.1.33\"}" --answer "$CARGO"
for rel in skipped failed; do
  never "a $rel release never runs the pin step" "\"key\":\"$PIN_KEY\"" \
    "\"key\":\"$REC_FIRST\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" \
    --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
    --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
    --answer "$MO.release>$MO/release_program.done={\"outcome\":\"$rel\",\"line\":\"-\"}" \
    --answer "$MO.release={\"outcome\":\"$rel\",\"line\":\"-\"}"
done

# The release step tells the run to restart after its own install.
expect "the release step holds the restart rule" 'the program changed' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
expect "the restart rule starts pr-merge again on the same PR" \
  'start pr-merge again on the same PR' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR"
LINE_SKIP='skipped: tag v1.2.3 exists'
expect "the merge step passes the release line to the copies text" \
  'instruction: [skipped: tag v1.2.3 exists]' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MERGED" --answer "$M.merge_after=false" --answer "$BR" \
  --answer "$MO.release>$MO/release_program.done={\"outcome\":\"skipped\",\"line\":\"$LINE_SKIP\"}" \
  --answer "$MO.release={\"outcome\":\"skipped\",\"line\":\"$LINE_SKIP\"}" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
never "a merge that did not finish never reaches the branch step" 'delete-merged-branch.sh' 'merge failed:' \
  --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MO.result={\"merged\":false,\"reason\":\"head moved\",\"refused\":false,\"evidence\":\"-\"}" --answer "$M.merge_after=false"

# merge_after: a ready PR that waits for another change never merges. A
# draft still gets marked ready, since only the merge waits.
expect "a draft still gets marked ready" \
  '"key":"merge_commit/make_ready.readied"' --entry merge_commit \
  --answer merge_commit.draft=true --answer merge_commit.owner_must_know=false
never "a ready PR with a merge order never reaches the merge" \
  '"key":"merge_commit/merge/merge_checked.sync"' '"key":"merge_commit/merge/wait_for_merge.noted"' \
  --entry merge_commit --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=true
never "a merge order never reaches the merge on the main path" \
  '"key":"merge_commit/merge/merge_checked.sync"' '"key":"merge_commit/merge/wait_for_merge.noted"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=true
expect "no merge order goes on to the merge" \
  '"key":"merge_commit/merge/merge_checked.sync"' --entry merge_commit \
  --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=false
# The wait posts one note per head, then releases the claim.
W=merge_commit/merge/wait_for_merge
never "a noted wait posts no second note" \
  "$W/post_note.posted" 'waiting for' --entry $W \
  --answer $W.noted=true --answer $W/release_claim.released=true
expect "a wait with its note posted releases the claim" 'waiting for' \
  --entry $W --answer $W.noted=true --answer $W/release_claim.released=true
expect "a wait with no note posts one first" \
  "\"key\":\"$W/post_note.posted\"" --entry $W --answer $W.noted=false
expect "a wait whose claim is not released says so" 'could not be released' \
  --entry $W --answer $W.noted=true --answer $W/release_claim.released=false

# author gate: main.rein runs it first. Only your own account's PR, or one the
# user asked to merge, goes on. Another author's PR is skipped with one note.
expect "an own PR reaches the merge" \
  '"key":"merge_commit/merge/merge_checked.sync"' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' \
  --answer author_gate.own_pr=true --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=false
never "an own PR is never asked whether the user asked" \
  '"key":"author_gate.merge_asked"' '"key":"main/prepare.stacked_on_parent"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=true
expect "a PR by another author is first asked whether the user asked" \
  '"key":"author_gate.merge_asked"' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=false
never "a PR by another author never reaches the merge unless asked or trusted" \
  '"key":"merge_commit/merge/merge_checked.sync"' \
  '"key":"merge_commit/skip_other_author.noted"' \
  --entry main --answer 'main.pr_state={"state":"open","error":"-"}' --answer author_gate.own_pr=false --answer author_gate.merge_asked=false \
  --answer author_gate.trusted_author=false
expect "a PR by another author is asked whether the author is trusted" \
  '"key":"author_gate.trusted_author"' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' \
  --answer author_gate.own_pr=false --answer author_gate.merge_asked=false
expect "a trusted author's PR in a personal repo reaches the merge" \
  '"key":"merge_commit/merge/merge_checked.sync"' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' \
  --answer author_gate.own_pr=false --answer author_gate.merge_asked=false \
  --answer author_gate.trusted_author=true \
  --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=false
expect "a PR by another author that the user asked to merge reaches the merge" \
  '"key":"merge_commit/merge/merge_checked.sync"' --entry main --answer 'main.pr_state={"state":"open","error":"-"}' \
  --answer author_gate.own_pr=false --answer author_gate.merge_asked=true \
  --answer main/prepare.stacked_on_parent=false \
  --answer 'main/prepare.text={"stale":false}' --answer "$NOT_ASKED" \
  --answer "$OWN_NONE" --answer "$HIST_NONE" --answer "$README_NONE" --answer "$ISSUES_ON" --answer "$GI_CHECK" --answer "$GI_POINTS" --answer "$GI_FOUND_NO" --answer "$GI_ISSUE" --answer "$GI_ABSENT" --answer "$GI_LINKED" \
  --answer merge_commit.draft=false \
  --answer "$CF_TARGET" --answer "$CF_OFF" --answer merge_commit/merge/merge_checked.merge_after=false
# A skipped PR posts one skip note per head, then releases the claim.
S=merge_commit/skip_other_author
expect "a skip with its note posted releases the claim" \
  'author is another' --entry $S \
  --answer $S.noted=true --answer $S/release_claim.released=true
expect "a skip with no note posts one first" \
  "\"key\":\"$S/post_note.posted\"" --entry $S --answer $S.noted=false
never "a noted skip posts no second note" \
  "\"key\":\"$S/post_note.posted\"" 'author is another' --entry $S \
  --answer $S.noted=true --answer $S/release_claim.released=true
expect "a skip whose claim is not released says so" 'could not be released' \
  --entry $S --answer $S.noted=true --answer $S/release_claim.released=false
# own-pr.sh fails closed: a URL that is not a pull request prints nothing and
# exits 2, so it is never read as an answer.
out=$(bash scripts/own-pr.sh https://example.invalid/x 2>/dev/null); rc=$?
if [ "$rc" = 2 ] && [ -z "$out" ]; then
  echo "ok   own-pr.sh exits 2 with no output for a url that is not a pull request"
else
  echo "FAIL own-pr.sh exits 2 with no output for a url that is not a pull request: exit $rc, out '$out'"; fail=1
fi
# pr-url.sh accepts a URL and owner/repo#N, and rejects anything else.
case $(bash scripts/pr-url.sh 'o/r#7') in
  https://github.com/o/r/pull/7) echo "ok   pr-url.sh accepts owner/repo#N" ;;
  *) echo "FAIL pr-url.sh accepts owner/repo#N"; fail=1 ;;
esac
case $(bash scripts/pr-url.sh https://github.com/o/r/pull/7/) in
  https://github.com/o/r/pull/7) echo "ok   pr-url.sh accepts a PR URL" ;;
  *) echo "FAIL pr-url.sh accepts a PR URL"; fail=1 ;;
esac
if out=$(bash scripts/pr-url.sh 'o/r#x'); then
  echo "FAIL pr-url.sh rejects o/r#x"; fail=1
elif [ -n "$out" ]; then
  echo "FAIL pr-url.sh prints nothing for o/r#x"; fail=1
else
  echo "ok   pr-url.sh rejects o/r#x with no output"
fi

# Code freeze: a ready PR whose base branch is under a code freeze is held
# before the merge. The check runs after the draft check and before the
# merge order check. The hold posts one note, then releases the claim.
CF_HOLD=merge_commit/hold_for_freeze
expect "the freeze check reads the repo and base branch first" \
  '"key":"merge_commit.target"' --entry merge_commit \
  --answer merge_commit.draft=false
expect "the freeze check calls code-freeze for the base branch" \
  'merge_commit.freeze>@code-freeze/main.own' --entry merge_commit \
  --answer merge_commit.draft=false --answer "$CF_TARGET"
expect "a freeze in force holds the merge with its reason and end" \
  'Merge held: code freeze (' --entry merge_commit \
  --answer merge_commit.draft=false --answer "$CF_TARGET" --answer "$CF_ON"
never "a held merge never reaches the merge order check" \
  '"key":"merge_commit/merge/merge_checked.merge_after"' 'Merge held: code freeze (' --entry merge_commit \
  --answer merge_commit.draft=false --answer "$CF_TARGET" --answer "$CF_ON"
expect "a freeze not in force goes on to the merge order check" \
  '"key":"merge_commit/merge/merge_checked.merge_after"' --entry merge_commit \
  --answer merge_commit.draft=false --answer "$CF_TARGET" --answer "$CF_OFF"
expect "the hold note names the reason and the end, or no end known" \
  'until 2026-11-20T18:00:00Z). When until is' --entry $CF_HOLD \
  --input reason=release-freeze --input until=2026-11-20T18:00:00Z
expect "a posted hold note goes on to release the claim" \
  '"key":"merge_commit/hold_for_freeze/release_claim.released"' \
  --entry $CF_HOLD --input reason=release-freeze \
  --input until=2026-11-20T18:00:00Z --answer $CF_HOLD.posted=true
expect "a hold ends waiting: code freeze, and says it did not merge" \
  'waiting PR: code freeze for PR' --entry $CF_HOLD \
  --input reason=release-freeze --input until=2026-11-20T18:00:00Z \
  --answer $CF_HOLD.posted=true --answer $CF_HOLD/release_claim.released=true
expect "a hold whose note is not posted says so" 'could not be posted' \
  --entry $CF_HOLD --input reason=release-freeze \
  --input until=2026-11-20T18:00:00Z --answer $CF_HOLD.posted=false \
  --answer $CF_HOLD/release_claim.released=true
expect "a hold whose claim is not released says so" 'could not be released' \
  --entry $CF_HOLD --input reason=release-freeze \
  --input until=2026-11-20T18:00:00Z --answer $CF_HOLD.posted=true \
  --answer $CF_HOLD/release_claim.released=false
path_never "a held merge never runs the merge script, at any step" \
  'merge-gated.sh' merge_commit "$CF_TARGET" "$CF_ON" \
  "$CF_HOLD.posted=true" "$CF_HOLD/release_claim.released=true"
# The code-freeze peer dependency is declared at any version.
if grep -q '"code-freeze": "\*"' package.json; then
  echo "ok   code-freeze is a peer dependency at any version"
else
  echo "FAIL code-freeze is a peer dependency at any version"; fail=1
fi
# The production-promotion hand-off needs its peer declared at any version.
if grep -q '"production-promotion": "\*"' package.json; then
  echo "ok   production-promotion is a peer dependency at any version"
else
  echo "FAIL production-promotion is a peer dependency at any version"; fail=1
fi
# A refused merge is never retried: the claim is released, then the owner is
# asked one question with the merge order. A GitHub refusal from the merge
# script is not a permission refusal: it keeps the failure path.
R="$MO.result={\"merged\":false,\"reason\":\"refused\",\"refused\":true,\"evidence\":\"gh: permission denied\"}"
F="$MO.result={\"merged\":false,\"reason\":\"head moved\",\"refused\":false,\"evidence\":\"-\"}"
NR="$MO/not_merged"
expect "a refused merge releases the claim first" \
  "\"key\":\"$NR.released\"" --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$R" --answer "$M.merge_after=false"
expect "a refused merge asks the owner for the merge order" \
  'Ask the user: Merge #A then #B' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$R" \
  --answer "$M.merge_after=false" --answer "$NR.released=true" \
  --answer "$NR.question={\"line\":\"Merge #A then #B? Reply: merge A and B\"}"
never "a refused merge is never retried" 'merge-gated.sh' \
  'Ask the user: Merge #A then #B' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$R" \
  --answer "$M.merge_after=false" --answer "$NR.released=true" \
  --answer "$NR.question={\"line\":\"Merge #A then #B? Reply: merge A and B\"}"
expect "a merge that failed without a refusal is skipped, not asked" \
  'skipped PR: merge failed:' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$F" \
  --answer "$M.merge_after=false"
expect "the merge step keeps a GitHub refusal off the refusal path" \
  'is not a permission' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$M.merge_after=false"

# The merge step stops at a refusal: it never runs the merge again, nor
# another merge command, and it quotes the refusal line.
expect "the merge step forbids a retry after a refusal" \
  'stop at once: do not run' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$M.merge_after=false"
# #36: the merge step never calls session tools after the merge.
expect "the merge step forbids session tools" \
  'Never call session or MCP tools' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$M.merge_after=false"
expect "the merge step forbids another merge command" \
  'do not try another merge command' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$M.merge_after=false"
expect "a refused merge puts the quoted line in the release comment" \
  "Refused at $SHA: gh: permission denied" --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer merge_commit/merge/merge_checked/merge_once.refused_before=false --answer "$M.merge_after=false" \
  --answer "$R"

# A head that was refused before, with its note on the PR, is never run again:
# the walk stops before the merge step, and no merge command is named.
RB=merge_commit/merge/merge_checked/merge_once.refused_before
never "a refused head is never run again" 'merge-gated.sh' \
  'refused before at' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer "$M.merge_after=false" \
  --answer "$RB=true"
# A refusal whose note cannot be posted is not asked and not retried: no later
# run could see it, so the run stops and says so.
expect "a refusal whose note is not posted stops, does not ask" \
  'Do not run this merge again' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer "$M.merge_after=false" \
  --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MO.result={\"merged\":false,\"reason\":\"refused\",\"refused\":true,\"evidence\":\"gh: permission denied\"}" \
  --answer "$MO/not_merged.released=false"
never "a refusal whose note is not posted never asks the owner" 'Ask the user' \
  'Do not run this merge again' --entry $M \
  --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" --answer "$M.merge_after=false" \
  --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MO.result={\"merged\":false,\"reason\":\"refused\",\"refused\":true,\"evidence\":\"gh: permission denied\"}" \
  --answer "$MO/not_merged.released=false"
# A merged PR outside this program goes to the after-merge path, never to a
# merge. The release outcome decides whether the merge made a new release.
F=finish_merged
MG="--entry main --answer main.pr_state={\"state\":\"merged\",\"error\":\"-\"}"
FREL="$F.release>merge_commit/merge/merge_checked/merge_once/release_program.done"
REL_OK="$FREL={\"outcome\":\"released\",\"line\":\"-\"}"
RET_OK="$F.release={\"outcome\":\"released\",\"line\":\"-\"}"
REL="$FREL={\"outcome\":\"skipped\",\"line\":\"-\"}"
RET="$F.release={\"outcome\":\"skipped\",\"line\":\"-\"}"
REL_F="$FREL={\"outcome\":\"failed\",\"line\":\"-\"}"
RET_F="$F.release={\"outcome\":\"failed\",\"line\":\"-\"}"
# A released release runs the pin step under finish_merged too: its answer is recorded only.
FPIN="$F.release>$MO/release_program/pin_readme.pin"
FPIN_OK="$FPIN={\"line\":\"opened https://github.com/o/r/pull/9\"}"
FVER_OK="$F.release>$MO/release_program/pin_readme/verify_release.check={\"line\":\"verified\"}"
FCARGO="$F.release>$MO/release_program/pin_readme/verify_release.cargo={\"has\":\"yes\"}"
expect "a merged PR goes to the release step first" \
  "\"key\":\"$FREL\"" $MG
never "a merged PR never reaches the author gate" '"key":"author_gate.own_pr"' \
  "\"key\":\"$FREL\"" $MG
never "a merged PR never reaches a merge" '"key":"merge_commit/merge/merge_checked' \
  "\"key\":\"$FREL\"" $MG
expect "a released merged PR runs the pin step" \
  "\"key\":\"$FPIN\"" $MG --answer "$REL_OK"
expect "the finish_merged pin step names the pin script" \
  '$P/scripts/pin-readme.sh' $MG --answer "$REL_OK"
expect "a released merged PR reaches the after-merge record check after the pin" \
  "\"key\":\"$A.record>$A/post_merge_record.check\"" $MG --answer "$REL_OK" \
  --answer "$FPIN_OK" --answer "$FVER_OK" --answer "$FCARGO" --answer "$RET_OK"
expect "a released merged PR is made with a new release" \
  'merged, with a new release' $MG --answer "$REL_OK" --answer "$FPIN_OK" --answer "$FVER_OK" --answer "$FCARGO" --answer "$RET_OK" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a skipped release changes no installed tool" \
  'Change no installed' $MG --answer "$REL" --answer "$RET" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a failed release changes no installed tool" \
  'Change no installed' $MG --answer "$REL_F" --answer "$RET_F" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a merged PR passes a failed release line to the copies text" \
  'even when it asks to install: [failed: install exit 2]' $MG \
  --answer "$FREL={\"outcome\":\"failed\",\"line\":\"failed: install exit 2\"}" \
  --answer "$F.release={\"outcome\":\"failed\",\"line\":\"failed: install exit 2\"}" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT"
expect "a merged PR records the merge before the ticket" \
  "\"key\":\"$A.record\"" $MG \
  --answer "$REL" --answer "$RET" --answer "$RECK"

# The record and the not-moved note are each posted once. A PR that already
# has one gets its check first, and no post instruction after a yes.
RECKEY="$A.record>$A/post_merge_record.check"
expect "the record check runs before the record post" \
  "\"key\":\"$RECKEY\"" --entry "$A" --input line=- --answer "$A.release=skipped"
expect "a recorded merge is not posted again" 'is already on it' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECKEY={\"state\":\"recorded\",\"error\":\"-\"}"
never "a recorded merge never reaches the record post" \
  'post-merge-record.sh' 'is already on it' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECKEY={\"state\":\"recorded\",\"error\":\"-\"}"
expect "a missing record is posted" 'post-merge-record.sh' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECKEY={\"state\":\"missing\",\"error\":\"-\"}"
TKEY="$U/note_open.check"
TICKET="--entry $U --answer $U.key={\"found\":true,\"key\":\"ABC-1\"}"
OPEN_PR="--answer $U.open={\"open\":true,\"links\":\"https://x/1\"}"
expect "an open sibling PR asks whether the not-moved note is on the ticket" \
  "\"key\":\"$TKEY\"" $TICKET $OPEN_PR
never "a ticket with its not-moved note posts no note again" \
  'Post one comment on ABC-1' 'The note is already on ABC-1' $TICKET $OPEN_PR \
  --answer "$TKEY={\"state\":\"recorded\",\"error\":\"-\"}"
expect "a ticket without its not-moved note posts it" \
  'Post one comment on ABC-1' $TICKET $OPEN_PR --answer "$TKEY={\"state\":\"missing\",\"error\":\"-\"}"

# An unreadable record check posts nothing and claims no posted record. The
# owner sees the gh error, and a rerun checks again.
UNREAD="$A.record>$A/post_merge_record.check={\"state\":\"unreadable\",\"error\":\"gh: HTTP 500\"}"
expect "an unreadable record check names the gh error" \
  'record is posted: gh: HTTP 500' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$UNREAD"
never "an unreadable record check never posts a record" \
  'post-merge-record.sh' 'record is posted: gh: HTTP 500' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$UNREAD"
expect "an unreadable record check answers posted false" \
  'Answer posted false. The merge' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$UNREAD"

# The merged comment and the no-transition comment are each posted once. A
# ticket that has the merged comment runs no transition and posts nothing.
MERGED_NOTED="--answer $MOVE.check={\"state\":\"recorded\",\"error\":\"-\"}"
FITS="--answer $MOVE/run_move.transition={\"fits\":true,\"id\":\"31\",\"name\":\"Ready\"}"
TICKET_OK="--entry $U --answer $U.key={\"found\":true,\"key\":\"ABC-1\"}"
TICKET_OK="$TICKET_OK --answer $U.open={\"open\":false,\"links\":\"-\"}"
expect "a ticket without the merged comment runs the transition" \
  'Run the transition with id' $TICKET_OK $FITS \
  --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}"
expect "a ticket with the merged comment says so" \
  'is already noted on ABC-1' $TICKET_OK $FITS $MERGED_NOTED
never "a ticket with the merged comment runs no transition" \
  'Run the transition with id' 'is already noted on ABC-1' \
  $TICKET_OK $FITS $MERGED_NOTED
never "a ticket with the merged comment posts no merged comment" \
  'merged as <the full merge commit' 'is already noted on ABC-1' \
  $TICKET_OK $FITS $MERGED_NOTED
NT="$MOVE/note_no_transition"
NO_FIT="--answer $MOVE/run_move.transition={\"fits\":false,\"id\":\"-\",\"name\":\"-\"}"
expect "a missing no-transition note is posted" 'Post one comment on ABC-1' \
  $TICKET_OK $NO_FIT --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}" \
  --answer "$NT.check={\"state\":\"missing\",\"error\":\"-\"}"
never "a no-transition note already on the ticket is not posted again" \
  'Post one comment on ABC-1' 'post nothing. Answer moved false' \
  $TICKET_OK $NO_FIT --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}" \
  --answer "$NT.check={\"state\":\"recorded\",\"error\":\"-\"}"

# The merged state is read by pr-state.sh. An open PR goes to the author gate,
# a closed PR is skipped, and an unreadable state merges nothing.
PS='main.pr_state={"state":"open","error":"-"}'
expect "an open PR goes to the author gate" '"key":"author_gate.own_pr"' \
  --entry main --answer "$PS"
expect "a closed PR is skipped without the author gate" 'it is closed' \
  --entry main --answer 'main.pr_state={"state":"closed","error":"-"}'
never "a closed PR never reaches the author gate" '"key":"author_gate.own_pr"' \
  'it is closed' --entry main \
  --answer 'main.pr_state={"state":"closed","error":"-"}'
expect "an unreadable state says so, with the gh error" \
  'merged: gh: HTTP 502' --entry main \
  --answer 'main.pr_state={"state":"unreadable","error":"gh: HTTP 502"}'
never "an unreadable state never reaches the author gate or a merge" \
  '"key":"author_gate.own_pr"' 'could not be read' --entry main \
  --answer 'main.pr_state={"state":"unreadable","error":"gh: HTTP 502"}'

# The release comment is posted once, after the last claim.
RN_REC="$A.released>$A/release_claim.note={\"state\":\"recorded\",\"error\":\"-\"}"
RN_UNREAD="$A.released>$A/release_claim.note={\"state\":\"unreadable\",\"error\":\"gh: HTTP 500\"}"
expect "a release comment is checked before it is posted" \
  "\"key\":\"$A.released>$A/release_claim.note\"" --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS
expect "a release comment already on the PR is not posted again" \
  'comment is already on it' --entry "$A" --input line=- --answer "$A.release=skipped" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $KIDS --answer "$RN_REC"
never "a recorded release comment is never posted" \
  'post a comment, 🤖 Released' 'comment is already on it' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_REC"
expect "a missing release comment is posted" 'post a comment, 🤖 Released' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS \
  --answer "$RELN"
expect "an unreadable release comment check posts nothing and says why" \
  'none was posted: gh: HTTP 500' --entry "$A" --input line=- --answer "$A.release=skipped" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $KIDS --answer "$RN_UNREAD"
never "an unreadable release comment check never posts" \
  'post a comment, 🤖 Released' 'none was posted: gh: HTTP 500' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_UNREAD"

# The Jira comments are read first. An unreadable read posts nothing, runs no
# transition, and says why.
U_UNREAD="$MOVE.check={\"state\":\"unreadable\",\"error\":\"jira 503\"}"
expect "an unreadable merged-as read runs no transition and says why" \
  'transition ran and nothing was posted: jira 503' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" --answer "$U_UNREAD"
never "an unreadable merged-as read never runs a transition" \
  'Run the transition with id' 'jira 503' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" --answer "$U_UNREAD" \
  $FITS
never "an unreadable merged-as read never posts the merged comment" \
  'merged as <the full merge commit' 'jira 503' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" --answer "$U_UNREAD"
NO_UNREAD="$NT.check={\"state\":\"unreadable\",\"error\":\"jira 503\"}"
never "an unreadable no-transition read never posts the note" \
  'Post one comment on ABC-1' 'note was posted: jira 503' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" \
  --answer "$U.open={\"open\":false,\"links\":\"-\"}" \
  --answer "$MOVE.check={\"state\":\"missing\",\"error\":\"-\"}" \
  $NO_FIT --answer "$NO_UNREAD"
OPEN_UNREAD="$U/note_open.check={\"state\":\"unreadable\",\"error\":\"jira 503\"}"
never "an unreadable not-moved read never posts the note" \
  'Post one comment on ABC-1' 'note was posted: jira 503' --entry $U \
  --answer "$U.key={\"found\":true,\"key\":\"ABC-1\"}" $OPEN_PR \
  --answer "$OPEN_UNREAD"

# A release comment is posted only for a claim of this account that is still
# active. An unclaimed PR posts nothing, and a failed release is named.
RN_UNCL="$A.released>$A/release_claim.note={\"state\":\"unclaimed\",\"error\":\"-\"}"
expect "a PR with no active claim of this account posts no release comment" \
  'No claim of this' --entry "$A" --input line=- --answer "$A.release=skipped" \
  --answer "$RECK" --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" \
  --answer "$CPS_S" $KIDS --answer "$RN_UNCL"
never "an unclaimed PR never posts a release comment" \
  'post a comment, 🤖 Released' 'No claim of this' --entry "$A" --input line=- \
  --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_UNCL"
expect "a failed release is named in the result line" \
  'name that failure in the result line' --entry "$A" --input line=- \
  --answer "$A.release=failed" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RELN"
never "a failed release posts the same release comment as a success" \
  'with the new release' 'name that failure' --entry "$A" --input line=- \
  --answer "$A.release=failed" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RELN"

# The branch must hold the current base head before the merge. A change that
# landed in parallel (two migrations with one version) then meets this PR's
# checks first.
SYNC_Q=merge_commit/merge/merge_checked
SYNC_UPDATED="$SYNC_Q.sync={\"result\":\"updated\",\"reason\":\"-\"}"
SYNC_BLOCKED="$SYNC_Q.sync={\"result\":\"blocked\",\"reason\":\"conflict\"}"
SYNC_SKIPPED="$SYNC_Q.sync={\"result\":\"skipped\",\"reason\":\"-\"}"
expect "the base head is synced before the commit question" \
  "\"key\":\"$SYNC_Q.sync\"" --entry $SYNC_Q --answer $SYNC_Q.merge_after=false
expect "the sync runs the bundled script" 'scripts/sync-base.sh' \
  --entry $SYNC_Q --answer $SYNC_Q.merge_after=false
expect "an updated branch waits for new checks" 'waiting PR: the branch got' \
  --entry $SYNC_Q --answer $SYNC_Q.merge_after=false --answer "$SYNC_UPDATED"
never "an updated branch never reaches the merge" \
  "\"key\":\"$SYNC_Q.checked\"" 'waiting PR:' \
  --entry $SYNC_Q --answer $SYNC_Q.merge_after=false --answer "$SYNC_UPDATED"
expect "a blocked sync skips and merges nothing" 'skipped PR: the branch cannot take' \
  --entry $SYNC_Q --answer $SYNC_Q.merge_after=false --answer "$SYNC_BLOCKED"
expect "an up-to-date branch goes straight to the checked head" \
  "\"key\":\"$SYNC_Q.checked\"" --entry $SYNC_Q \
  --answer $SYNC_Q.merge_after=false --answer "$SYNC_OK" --answer "$BUMP_NONE"
expect "a branch that cannot be updated keeps the old merge path" \
  "\"key\":\"$SYNC_Q.checked\"" --entry $SYNC_Q \
  --answer $SYNC_Q.merge_after=false --answer "$SYNC_SKIPPED"

# An end text starts with its typed word. The done step prints it as "instruction".
expect "a merged PR ends with the typed word merged" '"instruction":"merged PR.' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_REC"
never "a merged PR never keeps the old Return prefix" 'Return: merged PR' '"instruction":"merged PR.' \
  --entry "$A" --input line=- --answer "$A.release=skipped" --answer "$RECK" \
  --answer "$REC" --answer "$TK" --answer "$WTR" --answer "$WT" --answer "$CPS_S" $KIDS --answer "$RN_REC"
expect "a waiting PR ends with the typed word waiting" '"instruction":"waiting PR:' \
  --entry $SYNC_Q --answer $SYNC_Q.merge_after=false --answer "$SYNC_UPDATED"
expect "a closed PR ends with the typed word skipped" '"instruction":"skipped PR: it is closed.' \
  --entry main --answer 'main.pr_state={"state":"closed","error":"-"}'
# The asked text starts after the ask prose, so its return line is checked.
expect "a draft ask returns asked on its own line" '\nasked PR: mark it ready for review.' \
  --entry merge_commit --answer "merge_commit.draft=true" --answer "merge_commit.owner_must_know=true" \
  --answer merge_commit/ask_owner_ready.asked=true --answer merge_commit/ask_owner_ready.released=true
expect "a draft ready mark ends with the typed word readied" '"instruction":"readied PR:' \
  --entry merge_commit --answer "merge_commit.draft=true" --answer "merge_commit.owner_must_know=false" \
  --answer merge_commit/make_ready.readied=true --answer merge_commit/make_ready.noted=true \
  --answer merge_commit/make_ready.released=true
expect "a refused merge ends with the typed word refused" '"instruction":"refused PR at ' \
  --entry $M --answer "$SYNC_OK" --answer "$BUMP_NONE" --answer "$M.checked={\"sha\":\"$SHA\"}" \
  --answer merge_commit/merge/merge_checked/merge_once.refused_before=false \
  --answer "$MO.result={\"merged\":false,\"reason\":\"refused\",\"refused\":true,\"evidence\":\"gh: permission denied\"}" \
  --answer "$M.merge_after=false" --answer "$MO/not_merged.released=false"

exit $fail
