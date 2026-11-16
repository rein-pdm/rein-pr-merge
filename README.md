# pr-merge

A [Rein](https://github.com/tupe12334/rein) program. It merges one ready pull request. It first makes the pull request text match its diff, tracks each open review point, asks the owner about a draft, and merges only the commit that passed its checks.

It is the merge part of [rein-pr-handling](https://github.com/tupe12334/rein-pr-handling). That program hands a ready pull request here.

## Install

```sh
rein install -g github:tupe12334/rein-pr-merge#v0.3.0
```

## Use

Hand-off from pr-handling:

```text
@pr-merge/main(pr=<pull request link>)
```

A hand-off carries only string inputs, so the program asks the stacked question itself.

## Flow

- A stacked pull request, whose base branch is the head branch of another open pull request, is never merged into its parent branch. It is skipped as ready, and waits for the parent.
- The title and body are fixed first when they do not match the final diff (`edit_pr_text.rein`).
- Each open review point is tracked in the pull request's tracker (`track_points.rein`):
  - A Jira-linked pull request uses its Jira ticket, never a GitHub issue.
  - A repository that tracks work in GitHub issues gets one follow-up issue per pull request.
  - With no tracker, the owner is asked where the points go, or whether to merge without them. The ask is posted on the pull request with its head sha, and an owner answer counts only on that head.
  - A stale answer, on an older head or before a later review, counts for nothing. The run asks again.
- A draft is never merged. The owner is asked to mark it ready (`merge_commit/ask_owner_ready.rein`). The program never marks a draft ready.
- A ready pull request merges only at the head commit that passed its checks. `scripts/merge-gated.sh` pins the merge to that commit, so GitHub refuses it if the head moved (`merge_commit/merge.rein`).
- After a merge, the local copies are updated. An installed tool changes only with a new release, and only by its documented release install (`merge_commit/merge/after_merge.rein`).

## Results

- `merged <pr>`: the pull request is merged.
- `skipped <pr>: <reason>`: every other end.

## Requirements

The agent needs the GitHub CLI (`gh`), logged in. `scripts/has-ci.sh` decides whether the repository runs CI.

## Develop

Run `git config core.hooksPath .githooks` once. Pushes then run `rein check .` and `scripts/test-flow-rules.sh`, which walks the flow with fixed answers and checks each end.

## License

MIT
