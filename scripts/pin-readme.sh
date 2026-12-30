#!/usr/bin/env bash
# Open a PR that moves the README install pin of a Rein program to the tag its
# release made. The pin is the install line of README.md on the default branch,
# in either form: `rein install -g github:<owner>/<repo>#v...`, or
# `rein install -g "<name>@git+https://github.com/<owner>/<repo>(.git)#v..."`. A repo with no rein.json (not a Rein
# program) has only its `cargo install --git https://github.com/<owner>/<repo>
# ... --tag v...` line moved. Only that tag changes; package.json does not.
# An open pin PR (head branch docs/pin-*) is updated instead of opening another,
# only to a newer tag; its title and body then name the new tag. A reused pin
# branch with no PR is stale: when it conflicts with the default branch it is
# reset from the default branch, then pinned.
# An open pin PR for an older tag that cannot take the pin in place (its merge or
# its commit fails, e.g. a conflict) is superseded: a new pin PR opens, then the
# old PR gets a comment that names it and is closed. When several pin PRs are
# open (an earlier supersede failed), the newest by branch tag is the one used and
# each older one is superseded by the PR the run ends on, so a failed close is
# retried on the next run.
# Usage: pin-readme.sh <pr-url | owner/repo#N> <tag>
# Prints one result line and exits 0. Its first word is opened, updated, skipped
# or failed:
#   opened <url> | updated <url>
#   skipped: not a rein program | skipped: no pin | skipped: pin already <tag>
#   skipped: pin PR open <url> | skipped: pin PR closed <url> |
#     skipped: pin PR merged <url>
#   failed: close stale pin PR <url>: <reason> (new pin PR <url>) | failed: <reason>
# (The close failure follows the new PR, which stays open; no second PR opens.)
# A usage error prints usage and exits 2. A failed README commit deletes the
# branch this run made. A failed PR open leaves its branch: the next run commits
# the pin to that branch when its README lacks the tag, then opens the PR. A
# branch with a closed or merged PR is not reused.
set -Eeuo pipefail

errs="$(mktemp)"
tmp="$(mktemp -d)"
trap 'rm -rf "$errs" "$tmp"' EXIT
# In a $(...) subshell only fail it: bash 3.2 (macOS) runs this trap there even
# under "if !", and its text would become the captured value.
trap '[ "$BASH_SUBSHELL" = 0 ] || exit 1; echo "failed: error at line $LINENO"; exit 0' ERR

usage() {
  echo "usage: pin-readme.sh <pr-url | owner/repo#N> <tag>" >&2
  exit 2
}
[[ $# -eq 2 ]] || usage
[[ "$2" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
url="$(bash "$(dirname "$0")/pr-url.sh" "$1")" || usage
repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
tag="$2"
branch="docs/pin-$tag"
reuse=no
stale_url=""

if ! default="$(gh api "repos/$repo" --jq .default_branch 2>"$errs")"; then
  echo "failed: read repo: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
# pins: all moves the install and cargo pins; cargo moves only the cargo pin
# (a repo with no rein.json).
pins=all
if ! gh api "repos/$repo/contents/rein.json" >/dev/null 2>"$errs"; then
  grep -q 'HTTP 404' "$errs" || { echo "failed: read rein.json: $(tr '\n' ' ' <"$errs")"; exit 0; }
  pins=cargo
fi
# Prints why the README has no pin to move.
no_pin() {
  if [[ "$pins" == cargo ]]; then echo "skipped: not a rein program"; else echo "skipped: no pin"; fi
}
if ! readme="$(gh api "repos/$repo/readme" 2>"$errs")"; then
  grep -q 'HTTP 404' "$errs" && { no_pin; exit 0; }
  echo "failed: read README: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
printf '%s\n' "$readme" >"$tmp/readme.json"
# Decodes a contents JSON file $1 to the README file $2 and prints its path and
# blob sha.
decode() {
  node -e '
    const fs = require("fs");
    const [json, out] = process.argv.slice(1);
    const j = JSON.parse(fs.readFileSync(json, "utf8"));
    fs.writeFileSync(out, Buffer.from(j.content, "base64"));
    console.log(j.path);
    console.log(j.sha);
  ' "$1" "$2"
}
info="$(decode "$tmp/readme.json" "$tmp/readme.md")"
path="$(sed -n 1p <<<"$info")"
readme_sha="$(sed -n 2p <<<"$info")"

# Prints the tag of the first pin of README file $1 that differs from $tag, else
# the tag of the first pin, else nothing. When a pin names another tag, writes
# file $2 with the pins of that repo moved to $tag: the install line in the
# github: form and in the quoted git+https form (pins all), and the cargo install
# line with --git and --tag in either order.
# The repo part matches in any case; the tag is [0-9A-Za-z.+-] and never ends
# with a dot.
# shortcut: a cargo install line is matched per line, so a multi-line cargo command
# is missed; upgrade to a parser for that when it gives a wrong answer.
rewrite_pin() {
  node -e '
    const fs = require("fs");
    const [repo, tag, src, dst, mode] = process.argv.slice(1);
    const text = fs.readFileSync(src, "utf8");
    const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const word = (s) => esc(s).replace(/[a-zA-Z]/g, (c) => "[" + c.toLowerCase() + c.toUpperCase() + "]");
    const ver = "v[0-9][0-9A-Za-z+-]*(?:\\.[0-9A-Za-z+-]+)*";
    const found = [];
    let body = text;
    if (mode === "all") {
      const pat = new RegExp(esc("rein install -g ") + "\"?github:" + word(repo) + "#(" + ver + ")", "g");
      body = body.replace(pat, (s, t) => { found.push(t); return s.slice(0, s.length - t.length) + tag; });
      const gitPat = new RegExp(esc("rein install -g \"") + "[^\"@\\s]+@git\\+https://github\\.com/" + word(repo) + "(?:\\.git)?#(" + ver + ")(?=[\"\\s]|$)", "g");
      body = body.replace(gitPat, (s, t) => { found.push(t); return s.slice(0, s.length - t.length) + tag; });
    }
    const git = new RegExp("--git\\s+https://github\\.com/" + word(repo) + "(?:\\.git)?(?![\\w.-])");
    const cargoTag = new RegExp("(--tag[ =])(" + ver + ")");
    body = body.split("\n").map((line) => {
      if (!/cargo install\b/.test(line) || !git.test(line)) return line;
      const m = cargoTag.exec(line);
      if (!m) return line;
      found.push(m[2]);
      return line.replace(cargoTag, "$1" + tag);
    }).join("\n");
    if (found.length === 0) process.exit(0);
    console.log(found.find((t) => t !== tag) || found[0]);
    if (body !== text) fs.writeFileSync(dst, body);
  ' "$repo" "$tag" "$1" "$2" "$pins"
}
old="$(rewrite_pin "$tmp/readme.md" "$tmp/new.md")"
if [[ -z "$old" ]]; then
  no_pin
  exit 0
fi
if [[ "$old" == "$tag" ]]; then
  echo "skipped: pin already $tag"
  exit 0
fi

# Commits the README file $1 over blob $2 on the pin branch.
put_readme_once() {
  node -e '
    const fs = require("fs");
    const [file, sha, branch, message] = process.argv.slice(1);
    const content = fs.readFileSync(file).toString("base64");
    process.stdout.write(JSON.stringify({ message, content, sha, branch }));
  ' "$1" "$2" "$branch" "docs(readme): pin the install to $tag" >"$tmp/put.json" &&
    gh api -X PUT "repos/$repo/contents/$path" --input "$tmp/put.json" \
      >/dev/null 2>"$errs"
}

# Commits the README file $1 over blob $2 on the pin branch. A 409 means the
# README changed after its read: the pin moves again on a fresh read, once.
put_readme() {
  put_readme_once "$1" "$2" && return 0
  grep -q 'HTTP 409' "$errs" || return 1
  gh api "repos/$repo/contents/$path?ref=$branch" >"$tmp/retry.json" 2>"$errs" ||
    return 1
  local info retry_sha retry_old
  info="$(decode "$tmp/retry.json" "$tmp/retry.md")"
  retry_sha="$(sed -n 2p <<<"$info")"
  retry_old="$(rewrite_pin "$tmp/retry.md" "$tmp/retry-new.md")"
  if [[ -z "$retry_old" ]]; then
    echo "no pin in $path on $branch" >"$errs"
    return 1
  fi
  [[ "$retry_old" == "$tag" ]] && return 0
  put_readme_once "$tmp/retry-new.md" "$retry_sha"
}

# Resets the stale pin branch $branch to the default branch head. Only called
# for a branch with no PR, so no PR loses its commits. Exits 0 after a failed line.
reset_branch() {
  gh api -X DELETE "repos/$repo/git/refs/heads/$branch" >/dev/null 2>"$errs" ||
    { echo "failed: reset $branch: $(tr '\n' ' ' <"$errs")"; exit 0; }
  local head
  head="$(gh api "repos/$repo/git/ref/heads/$default" --jq .object.sha 2>"$errs")" ||
    { echo "failed: read $default: $(tr '\n' ' ' <"$errs")"; exit 0; }
  gh api -X POST "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" \
    >/dev/null 2>"$errs" ||
    { echo "failed: create $branch: $(tr '\n' ' ' <"$errs")"; exit 0; }
}

# Merges the default branch into $branch. A 409 on a stale reused branch resets
# it instead. Exits 0 after a failed line.
merge_default() {
  if ! gh api -X POST "repos/$repo/merges" -f "base=$branch" -f "head=$default" \
    >/dev/null 2>"$errs"; then
    if grep -q 'HTTP 409' "$errs" && [[ "$reuse" == yes ]]; then
      reset_branch
      return 0
    fi
    # Only a conflict (409) on a stale open PR is superseded; other errors still fail.
    if [[ "$reuse" == stale ]] && grep -q 'HTTP 409' "$errs"; then return 1; fi
    echo "failed: merge $default into $branch: $(tr '\n' ' ' <"$errs")"
    exit 0
  fi
}

# Reads the pin of $path on $branch: sets branch_sha and branch_old, and writes
# the pin moved to $tag to $tmp/branch-new.md. Exits 0 after a failed line.
read_branch_pin() {
  if ! gh api "repos/$repo/contents/$path?ref=$branch" >"$tmp/branch.json" 2>"$errs"; then
    echo "failed: read $path on $branch: $(tr '\n' ' ' <"$errs")"
    exit 0
  fi
  info="$(decode "$tmp/branch.json" "$tmp/branch.md")"
  branch_sha="$(sed -n 2p <<<"$info")"
  branch_old="$(rewrite_pin "$tmp/branch.md" "$tmp/branch-new.md")"
  if [[ -z "$branch_old" ]]; then
    echo "failed: no pin in $path on $branch"
    exit 0
  fi
}

# Commits $tmp/branch-new.md over $branch_sha on $branch. Exits 0 after a failed
# line; a stale open PR's branch returns 1 instead, and the caller supersedes it.
put_branch_pin() {
  if put_readme "$tmp/branch-new.md" "$branch_sha"; then return 0; fi
  if [[ "$reuse" == stale ]] && grep -q 'HTTP 409' "$errs"; then return 1; fi
  echo "failed: commit $path: $(tr '\n' ' ' <"$errs")"
  exit 0
}

# Exits 0 when tag $1 is strictly newer than tag $2 (vX.Y.Z), else 1.
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]; }

# Comments on the stale pin PR $2 that the new pin PR $1 supersedes, then closes
# it. Only a PR still open is commented and closed. Exits 0 after a failed line.
supersede() {
  local stale="$2" number="${2##*/}" state
  if ! state="$(gh api "repos/$repo/pulls/$number" --jq .state 2>"$errs")"; then
    echo "failed: read stale pin PR $stale: $(tr '\n' ' ' <"$errs")(new pin PR $1)"
    exit 0
  fi
  [[ "$state" == open ]] || return 0
  if ! gh api -X POST "repos/$repo/issues/$number/comments" \
    -f "body=🤖 Superseded by $1." >/dev/null 2>"$errs"; then
    echo "failed: comment on stale pin PR $stale: $(tr '\n' ' ' <"$errs")(new pin PR $1)"
    exit 0
  fi
  if ! gh pr close "$stale" >/dev/null 2>"$errs"; then
    echo "failed: close stale pin PR $stale: $(tr '\n' ' ' <"$errs")(new pin PR $1)"
    exit 0
  fi
}

# Supersedes each older open pin PR in $older by the pin PR $1.
supersede_older() {
  local url
  for url in $older; do supersede "$1" "$url"; done
}

# An open pin PR takes the pin when $tag is newer than its branch pin: its branch
# is updated, no PR opens. An older or same tag skips it.
open_line="$(gh api --paginate "repos/$repo/pulls?state=open" --jq '.[]
  | select(((.head.repo.full_name // "") | ascii_downcase) == ("'"$repo"'" | ascii_downcase)
    and (.head.ref | startswith("docs/pin-")))
  | [.head.ref, .html_url] | @tsv' 2>"$errs")" ||
  { echo "failed: read open PRs: $(tr '\n' ' ' <"$errs")"; exit 0; }
older=""
if [[ -n "$open_line" ]]; then
  # The newest branch tag is used; the older open pin PRs are left by a failed
  # supersede and are closed in favor of the PR this run ends on.
  # ponytail: orders by branch name, not the branch pin; an in-place update keeps
  # its first name, but it is always older than the PR that superseded it.
  open_line="$(sort -rV <<<"$open_line")"
  IFS=$'\t' read -r branch open_url <<<"$(sed -n 1p <<<"$open_line")"
  older="$(sed 1d <<<"$open_line" | cut -f 2)"
  read_branch_pin
  if ! newer "$tag" "$branch_old"; then
    supersede_older "$open_url"
    echo "skipped: pin PR open $open_url"
    exit 0
  fi
  # The pin is read before the merge. A merge that changes README makes the
  # commit a 409, and put_readme then moves the pin on a fresh read.
  reuse=stale
  if merge_default && put_branch_pin; then
    # The PR title and body name the new tag. Only the old tag text in the body changes.
    number="${open_url##*/}"
    old_tag="$branch_old"
    # The new tag stays unquoted: bash 3.2 (macOS) keeps quotes of a replacement.
    pr_body="$(gh api "repos/$repo/pulls/$number" --jq .body 2>"$errs")" &&
      gh api -X PATCH "repos/$repo/pulls/$number" -f "title=docs(readme): pin the install to $tag" \
        -f "body=${pr_body//"$old_tag"/$tag}" >/dev/null 2>"$errs" ||
      { echo "failed: retitle $open_url: $(tr '\n' ' ' <"$errs")"; exit 0; }
    supersede_older "$open_url"
    echo "updated $open_url"
    exit 0
  fi
  # The stale PR cannot take the pin in place: the pin opens as a new PR below,
  # and that PR supersedes it.
  stale_url="$open_url"
  branch="docs/pin-$tag"
  reuse=no
fi

existing=""
if gh api "repos/$repo/git/ref/heads/$branch" >/dev/null 2>"$errs"; then
  existing=yes
elif ! grep -q 'HTTP 404' "$errs"; then
  echo "failed: read branch $branch: $(tr '\n' ' ' <"$errs")"
  exit 0
fi

if [[ "$existing" == yes ]]; then
  # An earlier run made the branch. A PR from it, of any state, answers for it.
  if ! pr_line="$(gh api "repos/$repo/pulls?state=all&head=${repo%%/*}:$branch" \
    --jq '(map(select(.state == "open")) + map(select(.state != "open")))[0] // empty | [.state, (.merged_at // "-"), .html_url] | @tsv' 2>"$errs")"; then
    echo "failed: read PRs of $branch: $(tr '\n' ' ' <"$errs")"
    exit 0
  fi
  if [[ -n "$pr_line" ]]; then
    IFS=$'\t' read -r pr_state pr_merged pr_url <<<"$pr_line"
    if [[ "$pr_state" == open ]]; then
      echo "skipped: pin PR open $pr_url"
    elif [[ "$pr_merged" != "-" ]]; then
      echo "skipped: pin PR merged $pr_url"
    else
      echo "skipped: pin PR closed $pr_url"
    fi
    exit 0
  fi
  # No PR from the branch: the default branch comes in first, then the pin.
  reuse=yes
  merge_default
  # The pin must be on the branch before its PR opens.
  read_branch_pin
  if [[ "$branch_old" != "$tag" ]]; then put_branch_pin; fi
else
  head="$(gh api "repos/$repo/git/ref/heads/$default" --jq .object.sha 2>"$errs")" ||
    { echo "failed: read $default: $(tr '\n' ' ' <"$errs")"; exit 0; }
  gh api -X POST "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" \
    >/dev/null 2>"$errs" ||
    { echo "failed: create $branch: $(tr '\n' ' ' <"$errs")"; exit 0; }
  if ! put_readme "$tmp/new.md" "$readme_sha"; then
    gh api -X DELETE "repos/$repo/git/refs/heads/$branch" >/dev/null 2>&1 || true
    echo "failed: commit $path: $(tr '\n' ' ' <"$errs")"
    exit 0
  fi
fi

body="## Why

The release step made $tag. The README install line still names the old tag, so
a new install gets the old release. This PR moves that line to $tag. No code and
no package.json change.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
node -e '
  const [title, body, head, base] = process.argv.slice(1);
  process.stdout.write(JSON.stringify({ title, body, head, base }));
' "docs(readme): pin the install to $tag" "$body" "$branch" "$default" \
  >"$tmp/pr.json"
if ! pr_url="$(gh api -X POST "repos/$repo/pulls" --input "$tmp/pr.json" \
  --jq .html_url 2>"$errs")"; then
  echo "failed: open PR: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
if [[ -n "$stale_url" ]]; then supersede "$pr_url" "$stale_url"; fi
supersede_older "$pr_url"
echo "opened $pr_url"
