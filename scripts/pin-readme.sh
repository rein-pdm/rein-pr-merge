#!/usr/bin/env bash
# Open a PR that moves the README install pin of a Rein program to the tag its
# release made. The pin is the line `rein install -g github:<owner>/<repo>#v...`
# in README.md of the default branch. Only that tag changes; package.json does not.
# Usage: pin-readme.sh <pr-url | owner/repo#N> <tag>
# Prints one result line and exits 0. Its first word is opened, skipped or failed:
#   opened <url>
#   skipped: not a rein program | skipped: no pin | skipped: pin already <tag>
#   skipped: pin PR open <url>
#   failed: <reason>
# A usage error prints usage and exits 2. A failed PR open leaves its branch; the
# next run opens the PR from that branch when no PR is open from it.
set -euo pipefail

errs="$(mktemp)"
tmp="$(mktemp -d)"
trap 'rm -rf "$errs" "$tmp"' EXIT
trap 'echo "failed: error at line $LINENO"; exit 0' ERR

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

if ! default="$(gh api "repos/$repo" --jq .default_branch 2>"$errs")"; then
  echo "failed: read repo: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
if ! gh api "repos/$repo/contents/rein.json" >/dev/null 2>"$errs"; then
  grep -q 'HTTP 404' "$errs" && { echo "skipped: not a rein program"; exit 0; }
  echo "failed: read rein.json: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
if ! readme="$(gh api "repos/$repo/readme" 2>"$errs")"; then
  grep -q 'HTTP 404' "$errs" && { echo "skipped: no pin"; exit 0; }
  echo "failed: read README: $(tr '\n' ' ' <"$errs")"
  exit 0
fi
printf '%s\n' "$readme" >"$tmp/readme.json"
# Decodes the README to readme.md and prints its path and blob sha.
info="$(node -e '
  const fs = require("fs");
  const [json, out] = process.argv.slice(1);
  const j = JSON.parse(fs.readFileSync(json, "utf8"));
  fs.writeFileSync(out, Buffer.from(j.content, "base64"));
  console.log(j.path);
  console.log(j.sha);
' "$tmp/readme.json" "$tmp/readme.md")"
path="$(sed -n 1p <<<"$info")"
readme_sha="$(sed -n 2p <<<"$info")"

# Prints the tag of the first pin line, or nothing. When it names another tag,
# writes new.md with every pin of that repo moved to $tag. The repo part matches
# in any case; the tag is [0-9A-Za-z.+-] and never ends with a dot.
old="$(node -e '
  const fs = require("fs");
  const [repo, tag, src, dst] = process.argv.slice(1);
  const text = fs.readFileSync(src, "utf8");
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const word = (s) => esc(s).replace(/[a-zA-Z]/g, (c) => "[" + c.toLowerCase() + c.toUpperCase() + "]");
  const pat = esc("rein install -g github:") + word(repo) +
    "#(v[0-9][0-9A-Za-z+-]*(?:\\.[0-9A-Za-z+-]+)*)";
  const m = new RegExp(pat).exec(text);
  if (!m) process.exit(0);
  console.log(m[1]);
  if (m[1] !== tag) {
    fs.writeFileSync(dst, text.replace(new RegExp(pat, "g"), (s, t) =>
      t === m[1] ? s.slice(0, s.length - t.length) + tag : s));
  }
' "$repo" "$tag" "$tmp/readme.md" "$tmp/new.md")"
if [[ -z "$old" ]]; then
  echo "skipped: no pin"
  exit 0
fi
if [[ "$old" == "$tag" ]]; then
  echo "skipped: pin already $tag"
  exit 0
fi

existing=""
if gh api "repos/$repo/git/ref/heads/$branch" >/dev/null 2>"$errs"; then
  existing=yes
elif ! grep -q 'HTTP 404' "$errs"; then
  echo "failed: read branch $branch: $(tr '\n' ' ' <"$errs")"
  exit 0
fi

if [[ "$existing" == yes ]]; then
  # An earlier run made the branch: its PR is open, or that run failed before it.
  if ! open_pr="$(gh api "repos/$repo/pulls?state=open&head=${repo%%/*}:$branch" \
    --jq '.[0].html_url // ""' 2>"$errs")"; then
    echo "failed: read PRs of $branch: $(tr '\n' ' ' <"$errs")"
    exit 0
  fi
  if [[ -n "$open_pr" ]]; then
    echo "skipped: pin PR open $open_pr"
    exit 0
  fi
else
  head="$(gh api "repos/$repo/git/ref/heads/$default" --jq .object.sha 2>"$errs")" ||
    { echo "failed: read $default: $(tr '\n' ' ' <"$errs")"; exit 0; }
  gh api -X POST "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" \
    >/dev/null 2>"$errs" ||
    { echo "failed: create $branch: $(tr '\n' ' ' <"$errs")"; exit 0; }

  node -e '
    const fs = require("fs");
    const [file, sha, branch, message] = process.argv.slice(1);
    const content = fs.readFileSync(file).toString("base64");
    process.stdout.write(JSON.stringify({ message, content, sha, branch }));
  ' "$tmp/new.md" "$readme_sha" "$branch" "docs(readme): pin the install to $tag" \
    >"$tmp/put.json"
  gh api -X PUT "repos/$repo/contents/$path" --input "$tmp/put.json" \
    >/dev/null 2>"$errs" ||
    { echo "failed: commit $path: $(tr '\n' ' ' <"$errs")"; exit 0; }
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
echo "opened $pr_url"
