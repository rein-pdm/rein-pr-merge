# pr-merge

A [Rein](https://github.com/tupe12334/rein) program. It merges one ready pull request. It first makes the pull request text match its diff, tracks each open review point, asks the owner about a draft, and merges only the commit that passed its checks.

It is the merge part of [rein-pr-handling](https://github.com/tupe12334/rein-pr-handling). That program hands a ready pull request here.

## Install

```sh
rein install -g github:tupe12334/rein-pr-merge#v0.18.0
```

## Use

Hand-off from pr-handling:

```text
import { main } from "pr-merge";

main(pr=<pull request link>)
```

A hand-off carries only string inputs, so the program asks the stacked question itself.

## Flow

- A stacked pull request, whose base branch is the head branch of another open pull request, or of a merged one that is not the default branch, is never merged into its parent branch. It is skipped, and waits for the parent.
- The title and body are fixed first when they do not match the final diff (`edit_pr_text.rein`).
- Each open review point is tracked in the pull request's tracker (`track_points.rein`):
  - A pull request with its own Jira key (branch name, title or body) uses that Jira ticket, never a GitHub issue. No repository read is needed for it.
  - Otherwise the repository decides its tracker (`track_points/project.rein`), in this order:
    - A Jira project: three of its last 10 merged pull requests (`gh pr list --state merged -L 10`) carry a key of one project, or its README or CONTRIBUTING says its work or issues are tracked in Jira: a Jira project line, a Jira board or project link, or a step that asks for a Jira key in branch names or titles. A key named in passing does not count. The program then searches that Jira project for a ticket titled `Review follow-ups for <owner>/<repo>#<n>`. It takes the points on that ticket, or has the `issue-creation` peer program create it first, with the pull request linked in its description. It never opens a GitHub issue for the points. A ticket that cannot be created skips the pull request, which does not merge.
    - Else GitHub issues on (`gh api repos/<owner>/<repo> --jq .has_issues` prints `true`): one follow-up issue per pull request, titled `Review follow-ups for #<n>`, created or reused through `issue-creation` (`track_points/project/github_issue.rein`).
  - Any other repository tracks no point (`track_points/project/no_tracker.rein`), and the owner is never asked where the points go. The pull request merges only when no review point is open. Otherwise the program posts one 🤖 comment listing the open points, releases its claim, and stops with `skipped`.
  - An owner's comment that says to merge without tracking the points still merges the pull request. The comment counts only when it is by the owner, names the full head sha of the pull request, and is posted after the latest review.
  - An open critical review point (not fixed at the head, not answered with a disagree reply, its thread not resolved) stops the merge before any tracker is chosen: the program releases its claim and returns `skipped`. Each tracker takes only points that are not critical, so the Jira and GitHub-issue routes cannot merge past one.
  - Owner answers posted before this change on an open pull request are not read, and an owner comment without the head sha does not count. The program no longer asks where to track points, so an in-flight pull request needs a new owner comment to merge without tracking.
- A pull request by another GitHub account is never marked ready, commented on (except one skip note per head and the claim release), or merged, unless the user asked for that merge or the author is trusted in the user's personal repository. The author gate runs first, in `main.rein`, before any other step acts on the pull request. `scripts/own-pr.sh` prints `true` only when the PR author is the account the agent acts as, and prints `false` on any other case, including an API error. Otherwise the program asks one typed question: did the user, in this session, ask to merge this exact pull request? Without an ask, `scripts/trusted-author.sh` decides. It prints `true` only when the repository is owned by the account the agent acts as, and the author had a PR merged before in the owner's repos, or is `trusted: true` in `<owner>/people` (`people.json`). A trusted author's PR then goes through the same checks as the agent's own, including marking a draft ready. A workplace repository keeps the ask. Otherwise the program posts one 🤖 `Skipped at` note on its current head (`merge_commit/skip_other_author.rein`), releases its claim, and returns `skipped`.
- A draft is never merged. Its review loop is done when this runs, so the program asks one typed question: does the draft still have an owner-level item? This check runs in `merge_commit.rein`, after the author gate.
  - An owner-level item is a product decision still open, a user-visible behavior the owner has not decided, or a known risk the owner must accept. It means product direction, cost, security, a promise to customers, or a team-wide process. An item already tracked in a ticket does not count.
  - With an owner-level item, the owner is asked to mark the draft ready (`merge_commit/ask_owner_ready.rein`). That path never marks a draft ready.
  - With none, the program marks it ready for review (`merge_commit/make_ready.rein`). It requests reviewers: CODEOWNERS for the changed paths first, else the reviewers of the repository's recent merged pull requests. A personal repository with no other collaborator gets none. It posts a note, then releases its claim. It never merges in that run: the next run sees a ready pull request and merges it.
- A ready pull request whose base branch is under a code freeze never merges. The program reads the repo and base branch, then calls the `code-freeze` program (`merge_commit.rein`). When a freeze is in force, it posts one 🤖 `Merge held: code freeze (<reason>, until <end>)` note on the pull request, releases its claim, and returns `waiting: code freeze` (`merge_commit/hold_for_freeze.rein`). The freeze rules live in `code-freeze`, a peer program.
- A ready pull request that waits for another change to land never merges. The program asks one typed question: does the PR wait on another PR or change, such as `merge after core-api#2937`? If yes, it posts one 🤖 `Waiting for` note on its current head, releases its claim, and returns `waiting` (`merge_commit/merge/wait_for_merge.rein`). A draft still gets its ready mark first, since only the merge waits. The question is one agent answer, and a wrong `no` lets the merge run; the same class of risk as the other typed answers.
- A ready pull request merges only at the head commit that passed its checks. `scripts/merge-gated.sh` pins the merge to that commit, so GitHub refuses it if the head moved (`merge_commit/merge/merge_checked.rein`). A merge that the permission layer refuses is never retried: the claim is released with a note that names the refused head, and the owner is asked one question with the merge order (`merge_commit/merge/merge_checked/merge_once/not_merged.rein`). A later run finds that note and stops for the same head. If the note cannot be posted, the run stops and tells the owner, without asking. If the refusal note cannot be posted, a later run may try the merge again; the permission layer refuses it again, and the owner is asked again.
- A squash merge never puts a `Co-Authored-By: Claude Haiku` line on the default branch. `scripts/merge-gated.sh` builds the squash subject and body with `scripts/squash-message.sh` and passes them with `--subject` and `--body-file`. The subject is the PR title and ` (#N)`. The body is the commit messages. The script removes every Haiku trailer and keeps the other `Co-Authored-By` lines once each, at the end. If it removed a Haiku trailer and no Claude trailer is left, it adds the line in the env var `PR_MERGE_COAUTHOR`, when that var is set. The `--merge` and `--rebase` methods keep the commits, so they cannot clean trailers.
- After a merge, the branch is deleted by `scripts/delete-merged-branch.sh`, through a typed step (`merge_commit/merge/merge_checked/merge_once/delete_branch.rein`). It first points each open pull request based on that branch at the default branch, so the delete does not close it. It skips a pull request that is not merged, a fork branch and the default branch. A failed or refused delete never stops or undoes the merge: the flow goes on to the release question.
- After a merge, a Rein program at the merge commit is tagged `v<version>` and installed by `scripts/release-rein-program.sh`, through a typed step (`merge_once/release_program.rein`). A Rust repo whose workflow publishes on a `v` tag is tagged `v<version>` from its Cargo.toml (`[workspace.package]`, else `[package]`) and installed with `cargo install --git ... --tag ... --locked <package name>`: the `[package]` name, or the repo name for a workspace with no `[package]` name. Only `on.push.tags` counts, and only an entry `v*`, or `v` then a digit, `[` or `*` (such as `v[0-9]+.[0-9]+.[0-9]+`). A `!` negation, `vendor-*` and other keys named `tags` (a docker `with:` block) never count.

  If the merge leaves that Cargo version unchanged and adds CHANGELOG.md headings `## [X.Y.Z]` that the PR base did not have, the highest new heading is the version: only the tag is made, and `release.yml` publishes (`released: v<X.Y.Z> (tag only, release.yml publishes)`). That version must be higher than every heading of the PR base and than the newest `v` tag, or the release is skipped (`changelog version <X.Y.Z> not newer than <highest>`). The other new headings are listed in a `note:` line. The release workflow must read the version from the tag (`GITHUB_REF` or `github.ref`), or the release is skipped (`release workflow does not take the version from the tag`).

  A Rust release happens only in a repo the account owns or administers (a workplace repo is never tagged). A feature PR must bump that version, or add that heading, for a release to happen. After each install, the installed version must equal the tag's version. A rein program is found by its package name, with or without the `@scope/`. A mismatch retries the install once (a Rust retry uses `--force`), then fails with the captured output. An existing tag is skipped, never moved. A failed release never stops or undoes the merge, and only `released` answers the release question yes.
- After a merge, the first step posts one merge record comment on the pull request (`merge_commit/merge/after_merge/post_merge_record.rein`). The comment starts with `🤖 Merge record`. It answers who merged, when and why. The agent writes only its reasons to a file: the gates that passed, with links. `scripts/merge-record.sh <pr-url> <agent> <model> <trigger> <why-file>` reads every other fact from GitHub and the environment: the PR, the merge commit and the merged head, the merge method (inferred for squash and rebase), the UTC merge time, the GitHub login that merged, the host, the Actions workflow, runner and run link, the Claude session id, the program version, the checks at the merged head (`no CI; local gate` when none), the review decision, the agent review (the latest counted verdict, by the same rule as pr-handling's `pr-state.sh`), the latest reviews and the labels. The runner can set `PR_MERGE_MODEL` and `PR_MERGE_AGENT`. A non-empty value replaces the `<model>` or `<agent>` argument. The argument is the fallback. The checks sit in a collapsed list. The agent posts the output with `gh pr comment --body-file`, and retries a failure up to 4 times. If the post still fails, the result says so. The merge stands. The comment is separate from the 🤖 `Released by` claim note.
- After a merge, the Jira ticket of the pull request moves to the status that means its code is merged (`merge_commit/merge/after_merge/update_ticket.rein`):
  - The Jira key comes from the branch name first. With no key there, it comes from the title, then the body. The chosen level needs exactly one distinct key. With several keys at that level, or none in all three, the step is skipped: `no ticket`. A branch key with any other key in the title also skips it: `no ticket`.
  - A ticket with another open pull request for its key, or for one of its sub-tasks, does not move. The step comments which pull requests are still open.
  - Otherwise it finds the transition that means code merged, in the team's own workflow (`update_ticket/move.rein`). It never guesses: with none, it comments and returns `no fitting transition`.
  - It runs the transition, then comments `🤖 <pull request> merged as <sha>.` on the ticket. It returns the ticket's status, and whether it moved.
- After a merge, the local copies are updated. An installed tool changes only with a new release, and only by its documented release install (`merge_commit/merge/after_merge.rein`).
- After the local copies, the agent starts `scripts/update-base-children.sh` and does not wait for it (`merge_commit/merge/after_merge/update_base_children.rein`). The script runs detached. It updates each open pull request whose base is the branch the merged pull request went into, with the GitHub update-branch API. It updates only pull requests of this account or of a trusted author (`scripts/own-pr.sh`, `scripts/trusted-author.sh`), so it never pushes to another account's branch. It skips each one with conflicts, and each one whose mergeable state GitHub has not computed after 5 reads. It writes one line per pull request to a log in `$TMPDIR`, and removes its logs older than 7 days. A failed start or a failed update never stops or undoes the merge.
- A pull request that was merged outside this program (by hand, or by another merge) gets the same after-merge steps, and never a merge:
  - `main` reads the state with `scripts/pr-state.sh`: `merged` goes to the after-merge path, `closed` is skipped, and `unreadable` merges nothing and says why.
  - `finish_merged.rein` passes the release outcome on: `released` makes a new release, and `failed` is named in the result line.
  - `after_merge.rein` posts the merge record, moves the ticket, updates the local copies, starts the update of the pull requests on the same base, then releases the claim.
  - After a `released` merge, `merge_commit/merge/after_merge/refresh_docs.rein` checks with `scripts/is-language-repo.sh` whether the repo is `rein-lang/rein`. It releases the claim in every case. Only for `rein-lang/rein`, and only after the claim is released, does it hand off `post-release` as its last step, so the docs and examples follow the release. A claim that is not released stops the hand-off. Every other merge ends as before.
  - Each comment is read first, and posted once. The merge record is checked by `scripts/has-merge-record.sh`. The release comment is checked by `scripts/release-note.sh`. It counts only comments of this account, and posts only for a claim of this account that is still active. Its line `- After-merge: <pr>` marks it, so an older skip note never counts. The Jira comments are read through the Atlassian tools.
  - Any read that fails posts nothing and says why, so a rerun checks again.

## Results

- `merged <pr>`: the pull request is merged.
- `waiting: code freeze`: a code freeze holds the merge. The pull request is not merged.
- `skipped <pr>: <reason>`: every other end.

## Requirements

The agent needs the GitHub CLI (`gh`), logged in, and the Atlassian tools for a Jira-linked pull request, or for a repository that works in Jira (the tracker and ticket steps). The `code-freeze` program is a peer dependency (`rein install -g github:tupe12334/rein-code-freeze#v0.1.0`). The `issue-creation` program is a peer dependency too: it creates or reuses every follow-up issue and ticket. `scripts/has-ci.sh` decides whether the repository runs CI. `scripts/own-pr.sh` decides whether the PR author is the account the agent acts as. It takes a PR URL or `owner/repo#N`, like the other scripts. It fails closed: an API error prints `false`, and a PR it cannot parse prints nothing and exits 2.

## Develop

Run `git config core.hooksPath .githooks` once. Pushes then run `rein check .`, `scripts/test-flow-rules.sh`, which walks the flow with fixed answers and checks each end, and `scripts/test-delete-merged-branch.sh` and `scripts/test-update-base-children.sh`, which check the branch scripts with a stub `gh`. `scripts/sabotage-owner-must-know.sh`, `scripts/sabotage-stacked-criterion.sh`, `scripts/sabotage-merge-after.sh` and `scripts/sabotage-author-gate.sh`, `scripts/sabotage-trusted-author-gate.sh` and `scripts/sabotage-freeze-hold.sh` each remove one guarded branch from a copy and check that a walk fails.

## License

MIT
