# pr-merge

A [Rein](https://github.com/tupe12334/rein) program. It merges one ready pull request. It first makes the pull request text match its diff, tracks each open review point, asks the owner about a draft, and merges only the commit that passed its checks.

It is the merge part of [rein-pr-handling](https://github.com/tupe12334/rein-pr-handling). That program hands a ready pull request here.

## Install

```sh
rein install -g github:tupe12334/rein-pr-merge#v0.7.0
```

## Use

Hand-off from pr-handling:

```text
@pr-merge/main(pr=<pull request link>)
```

A hand-off carries only string inputs, so the program asks the stacked question itself.

## Flow

- A stacked pull request, whose base branch is the head branch of another open pull request, or of a merged one that is not the default branch, is never merged into its parent branch. It is skipped as ready, and waits for the parent.
- The title and body are fixed first when they do not match the final diff (`edit_pr_text.rein`).
- Each open review point is tracked in the pull request's tracker (`track_points.rein`):
  - A Jira-linked pull request uses its Jira ticket, never a GitHub issue.
  - A repository that tracks work in GitHub issues gets one follow-up issue per pull request.
  - With no tracker, the owner is asked where the points go, or whether to merge without them. The ask is posted on the pull request with its head sha, and an owner answer counts only on that head.
  - A stale answer, on an older head or before a later review, counts for nothing. The run asks again.
- A draft is never merged. Its review loop is done when this runs, so the program asks one typed question: does the draft still have an owner-level item?
  - An owner-level item is a product decision still open, a user-visible behavior the owner has not decided, or a known risk the owner must accept. It means product direction, cost, security, a promise to customers, or a team-wide process. An item already tracked in a ticket does not count.
  - With an owner-level item, the owner is asked to mark the draft ready (`merge_commit/ask_owner_ready.rein`). That path never marks a draft ready.
  - With none, the program marks it ready for review (`merge_commit/make_ready.rein`). It requests reviewers: CODEOWNERS for the changed paths first, else the reviewers of the repository's recent merged pull requests. A personal repository with no other collaborator gets none. It posts a note, then releases its claim. It never merges in that run: the next run sees a ready pull request and merges it.
- A ready pull request that waits for another change to land never merges. The program asks one typed question: does the PR wait on another PR or change, such as `merge after core-api#2937`? If yes, it posts one 🤖 `Waiting for` note on its current head, releases its claim, and returns `waiting` (`merge_commit/merge/wait_for_merge.rein`). A draft still gets its ready mark first, since only the merge waits. The question is one agent answer, and a wrong `no` lets the merge run; the same class of risk as the other typed answers.
- A ready pull request by another GitHub account never merges unless the user explicitly asked for that merge. The program asks whether the author is the account it acts as. If not, it asks whether the user asked, in this session, to merge that exact pull request. With no ask, it releases its claim and returns `skipped` (`merge_commit/merge.rein`). Each answer is one agent answer, the same class of risk as the other typed answers.
- A ready pull request merges only at the head commit that passed its checks. `scripts/merge-gated.sh` pins the merge to that commit, so GitHub refuses it if the head moved (`merge_commit/merge/merge_checked.rein`).
- After a merge, the local copies are updated. An installed tool changes only with a new release, and only by its documented release install (`merge_commit/merge/after_merge.rein`).

## Results

- `merged <pr>`: the pull request is merged.
- `skipped <pr>: <reason>`: every other end.

## Requirements

The agent needs the GitHub CLI (`gh`), logged in. `scripts/has-ci.sh` decides whether the repository runs CI.

## Develop

Run `git config core.hooksPath .githooks` once. Pushes then run `rein check .` and `scripts/test-flow-rules.sh`, which walks the flow with fixed answers and checks each end. `scripts/sabotage-owner-must-know.sh`, `scripts/sabotage-stacked-criterion.sh`, `scripts/sabotage-merge-after.sh` and `scripts/sabotage-author-gate.sh` each remove one guarded branch from a copy and check that a walk fails.

## License

MIT
