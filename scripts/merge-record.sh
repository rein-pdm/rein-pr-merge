#!/usr/bin/env bash
# Print one markdown comment body that records who merged a PR, when and why.
# The facts come from gh and the environment. The agent adds only the reasons,
# in a file. Prints nothing else on stdout.
# Usage: merge-record.sh <pr-url> <agent> <model> <trigger> <why-file>
set -uo pipefail

if [[ $# -ne 5 ]] || [[ ! "$1" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$ ]]; then
  echo "usage: merge-record.sh <pr-url> <agent> <model> <trigger> <why-file>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"
pr="https://github.com/$repo/pull/$number"
agent=$2 model=$3 trigger=$4 why_file=$5
# The runner sets these, not the agent: a non-empty value wins over the argument.
[[ -z "${PR_MERGE_AGENT:-}" ]] || agent=$PR_MERGE_AGENT
[[ -z "${PR_MERGE_MODEL:-}" ]] || model=$PR_MERGE_MODEL
here="$(cd "$(dirname "$0")" && pwd)"

pv="$(gh pr view "$pr" --json state,mergedAt,mergedBy,mergeCommit,headRefOid,baseRefName,reviewDecision,latestReviews,labels)" || {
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

reviews="$(j '.latestReviews[]? | "- \(.author.login): \(.state)"')"
[[ -n "$reviews" ]] || reviews="- none"
labels="$(j '[.labels[].name] | join(", ")')"
version="$(jq -r .version "$here/../package.json" 2>/dev/null || echo unknown)"

who="- Merged by: $(j '.mergedBy.login // "unknown"')
- Agent: $agent
- Model: $model
- Host: $(hostname)"
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  who="$who
- Workflow: ${GITHUB_WORKFLOW:-unknown}
- Runner: ${RUNNER_NAME:-unknown}
- Run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-$repo}/actions/runs/${GITHUB_RUN_ID:-unknown}"
fi
[[ -z "${CLAUDE_SESSION_ID:-}" ]] || who="$who
- Claude session: $CLAUDE_SESSION_ID"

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
- Labels: ${labels:-none}
- Latest reviews:
$(sed 's/^/  /' <<<"$reviews")

$why

<details><summary>Checks at the merged head</summary>

$checks

</details>
OUT
