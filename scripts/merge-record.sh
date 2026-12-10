#!/usr/bin/env bash
# Print one markdown comment body that records who merged a PR, when and why.
# The facts come from gh and the environment. The agent adds only the reasons,
# in a file. Prints nothing else on stdout.
# Usage: merge-record.sh <pr-url> <agent> <model> <trigger> <why-file>
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if [[ $# -ne 5 ]] || ! ref="$("$dir/pr-url.sh" "$1")"; then
  echo "usage: merge-record.sh <pr-url | owner/repo#N> <agent> <model> <trigger> <why-file>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"
pr="https://github.com/$repo/pull/$number"
agent=$2 model=$3 trigger=$4 why_file=$5
# The runner sets these, not the agent: a non-empty value wins over the argument.
[[ -z "${PR_MERGE_AGENT:-}" ]] || agent=$PR_MERGE_AGENT
[[ -z "${PR_MERGE_MODEL:-}" ]] || model=$PR_MERGE_MODEL
here="$(cd "$(dirname "$0")" && pwd)"

pv="$(gh pr view "$pr" --json state,mergedAt,mergedBy,mergeCommit,headRefOid,baseRefName,reviewDecision,labels)" || {
  echo "merge-record.sh: cannot read $pr" >&2
  exit 1
}
if [[ "$(jq -r .state <<<"$pv")" != MERGED ]]; then
  echo "merge-record.sh: $pr is not merged" >&2
  exit 1
fi
j() { jq -r "$1" <<<"$pv"; }
merge_sha="$(j '.mergeCommit.oid // "unknown"')"
head_sha="$(j '.headRefOid')"

# An unreadable side fact never stops the record.
api() { gh api "$@" 2>/dev/null || echo '{}'; }
commit="$(api "repos/$repo/commits/$merge_sha")"
parents="$(jq -r '.parents | length' <<<"$commit" 2>/dev/null || echo 0)"
subject="$(jq -r '.commit.message // "" | split("\n")[0]' <<<"$commit")"
# The merged head's own commit, read for its files; empty when it cannot be read.
head_commit="$(gh api "repos/$repo/commits/$head_sha" 2>/dev/null)" || head_commit=""
# shortcut: squash and rebase look alike without the repo settings; the
# "(#N)" title suffix of a squash commit decides, so say "inferred".
if [[ "$parents" -gt 1 ]]; then
  method="merge commit"
elif [[ "$subject" == *"(#$number)" ]]; then
  method="squash (inferred)"
elif [[ "$parents" -eq 1 ]]; then
  method="rebase (inferred)"
else
  method="unreadable"
fi

runs="$(api "repos/$repo/commits/$head_sha/check-runs")"
status="$(api "repos/$repo/commits/$head_sha/status")"
checks="$({
  jq -r '.check_runs[]? | "- \(.name): \(.conclusion // .status)"' <<<"$runs"
  jq -r '.statuses[]? | "- \(.context): \(.state)"' <<<"$status"
})"
[[ -n "$checks" ]] || checks="no CI; local gate"

# The counted agent review: the verdict rules of rein-pr-handling scripts/pr-state.sh.
# A COMMENTED review by the authenticated login with a verdict: the one at the
# head first, else the latest at an earlier commit, marked as such.
# A failed read is "unknown", never "none counted": the record still prints.
me="$(gh api user --jq .login 2>/dev/null | tr '[:upper:]' '[:lower:]')" || me=""
all_reviews="$(gh api --paginate "repos/$repo/pulls/$number/reviews" 2>/dev/null | jq -s 'add // []')" || all_reviews=""
# The latest review per login, from the REST list. latestReviews leaves out
# COMMENTED reviews on an own PR, so it is not read. Like latestReviews, a
# later COMMENTED or DISMISSED review never hides an approval or a change
# request, and a PENDING review never prints. GitHub sets a dismissed review's
# own state to DISMISSED, so the approval before it shows again.
if [[ -z "$all_reviews" ]]; then
  reviews="- unknown (could not read reviews)"
else
  reviews="$(jq -r 'map(select(.state != "PENDING"))
    | group_by(.user.login // "" | ascii_downcase)
    | map((map(select(.state == "APPROVED" or .state == "CHANGES_REQUESTED"))
        | max_by(.submitted_at)) // max_by(.submitted_at))
    | sort_by(.submitted_at)
    | .[] | "- \(.user.login // ""): \(.state) at \((.commit_id // "unknown")[0:7])"' <<<"$all_reviews")" ||
    reviews="- unknown (could not read reviews)"
  [[ -n "$reviews" ]] || reviews="- none"
fi
review_defs='
def body_lines: [(.body // "") | split("\n")[] | sub("^\\s+"; "")];
def body_has($re): body_lines | any(test($re; "i"));
def exact_line($re): body_lines | any(test($re));
def first_line: body_lines | map(select(length > 0)) | .[0] // "";
def is_self: first_line | startswith("🤖 Self-review:");
def crit:
  body_has("^Verdict:\\s*critical problems")
  or body_has("^Critical problems:\\s*found");
def clean:
  exact_line("^Verdict: no critical problems\\s*$")
  and (is_self | not);
def verdict:
  "\(if crit then "critical problems" else "no critical problems" end) by \(.user.login) at \(.submitted_at) (\(.html_url))";
'
agent_rules="$review_defs"'
[.[] | select(.state == "COMMENTED"
  and ((.user.login // "") | ascii_downcase) == $me and (crit or clean))] as $counted
| ([$counted[] | select(.commit_id == $head)] | max_by(.submitted_at)) as $at_head
| if $at_head then $at_head | verdict
  elif ($counted | length) > 0 then
    ($counted | max_by(.submitted_at)) | "\(verdict) (at \((.commit_id // "unknown")[0:7]), not the merged head; later commits are not covered)"
  else empty end
'
agent_review="unknown (could not read reviews)"
if [[ -n "$me" && -n "$all_reviews" ]]; then
  agent_review="$(jq -r --arg head "$head_sha" --arg me "$me" "$agent_rules" <<<"$all_reviews")" ||
    agent_review="unknown (could not read reviews)"
  [[ -n "$agent_review" ]] || agent_review="none counted"
fi
# The reviewed head. A merged head that is a version-only bump of its parent (by its
# files, not its subject) is reviewed only at that parent, and only by a counted clean
# verdict at the parent. The pin lines are those readme-pin-version.sh writes.
bump_shape='
def chg: (.patch // "") | split("\n") | map(select(test("^[+-]")));
def minus: chg | map(select(startswith("-")) | .[1:]);
def plus: chg | map(select(startswith("+")) | .[1:]);
def rx: gsub("[.]"; "\\.");
def pin: "rein install -g (github:(?i:" + ($repo | rx) + ")#|\"[^\"@[:space:]]+@git\\+https://github\\.com/(?i:" + ($repo | rx) + ")(\\.git)?#)v[0-9][0-9A-Za-z+-]*(\\.[0-9A-Za-z+-]+)*";
def norm: map(gsub(pin; "P")) | sort;
def pkg_ok: (minus | length) == 1 and (plus | length) == 1
  and ((minus + plus) | all(test("^  \"version\"[[:space:]]*:[[:space:]]*\"[^\"]*\",?$")));
def readme_ok: ((minus + plus) | length > 0 and all(test(pin)))
  and ((minus | norm) == (plus | norm));
(.files // []) as $f
| ($f | map(select(.filename == "package.json"))) as $p
| ($f | map(select(.filename | test("(^|/)readme([.][a-z0-9]+)?$"; "i")))) as $r
| ($f | length) >= 1 and ($f | length) < 300 and ($p | length) == 1 and ($r | length) <= 1
  and ($p | length) + ($r | length) == ($f | length)
  and ($p[0] | pkg_ok) and all($r[]; readme_ok)
'
reviewed_head="\`$head_sha\` (the merged head; its verdict is in Agent review above)"
if [[ -z "$head_commit" ]]; then
  reviewed_head="unknown (could not read the merged head)"
elif [[ "$(jq -r --arg repo "$repo" "$bump_shape" <<<"$head_commit" 2>/dev/null)" == true ]]; then
  bump_parent="$(jq -r '.parents[0].sha // empty' <<<"$head_commit")"
  if [[ -n "$bump_parent" && -n "$me" && -n "$all_reviews" ]] &&
    jq -e --arg p "$bump_parent" --arg me "$me" "$review_defs"'
      [.[] | select(.state == "COMMENTED" and .commit_id == $p
        and ((.user.login // "") | ascii_downcase) == $me)]
      | sort_by(.submitted_at) | last
      | select(. != null and clean and (crit | not))' <<<"$all_reviews" >/dev/null 2>&1; then
    reviewed_head="\`$bump_parent\` (the merged head is a version-only bump of the reviewed head)"
  else
    reviewed_head="none (the merged head \`$head_sha\` is a version-only bump with no counted clean verdict at its parent: unreviewed)"
  fi
elif [[ "$(jq -r '.commit.message // "" | split("\n")[0]' <<<"$head_commit")" == "chore: bump version at merge ("* ]]; then
  # The subject only adds the unreviewed warning: a bump-named commit that is not version-only.
  reviewed_head="none (the merged head \`$head_sha\` is a bump commit that is not version-only: not reviewed)"
fi
labels="$(j '[.labels[].name] | join(", ")')"
version="$(jq -r .version "$here/../package.json" 2>/dev/null || echo unknown)"

# The merger identity lines of scripts/merger-identity.sh, as "- " items.
identity="$(PR_MERGE_AGENT="$agent" PR_MERGE_MODEL="$model" "$here/merger-identity.sh" "$repo" | sed 's/^/- /')"
who="- Merged by: $(j '.mergedBy.login // "unknown"')
$identity"
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  who="$who
- Workflow: ${GITHUB_WORKFLOW:-unknown}
- Runner: ${RUNNER_NAME:-unknown}
- Run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-$repo}/actions/runs/${GITHUB_RUN_ID:-unknown}"
fi
[[ "$method" != "rebase (inferred)" ]] || who="$who
- Commit identity: none (rebase keeps commits)"

if [[ -r "$why_file" && -s "$why_file" ]]; then
  why="$(cat "$why_file")"
else
  why="(the agent gave no reasons)"
fi

cat <<OUT
🤖 Merge record

**What**
- PR: $pr
- Merge commit: \`$merge_sha\` ($method)
- Head merged: \`$head_sha\`
- Reviewed head: $reviewed_head
- Base: $(j .baseRefName)

**When**
- Merged at: $(j .mergedAt) (UTC)

**Who**
$who

**Which program**
- pr-merge $version
- Trigger: $trigger

**Why**
- Review decision: $(j '.reviewDecision | if . == "" or . == null then "none" else . end')
- Agent review: $agent_review
- Labels: ${labels:-none}
- Latest reviews:
$(sed 's/^/  /' <<<"$reviews")

$why

<details><summary>Checks at the merged head</summary>

$checks

</details>
OUT
