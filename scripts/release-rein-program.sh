#!/usr/bin/env bash
# Tag a merged PR's merge commit as v<version> and install that release with
# rein, when the repo is a Rein program at that commit. Never moves a tag.
# Usage: release-rein-program.sh <pr-url>
# Prints one line per step, then one result line. The first word of the result
# is released, skipped or failed:
#   skipped: not merged | not a rein program | tag v<version> exists
#   released: v<version>
#   failed: <reason>            (exit 1; the caller never retries)
# A Rein program has a rein engine or a .rein entry in files in package.json.
# Needs node, which rein itself needs, to read package.json.
set -euo pipefail

errs="$(mktemp)"
trap 'rm -f "$errs"' EXIT
trap 'echo "failed: error at line $LINENO"; exit 1' ERR

if [[ ! "${1:-}" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$ ]]; then
  echo "usage: release-rein-program.sh <pr-url>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

merged="$(gh api "repos/$repo/pulls/$number" --jq .merged)"
if [[ "$merged" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi

# Only a PR merged into the default branch releases: a stacked PR merged into
# its parent must never get the tag.
base="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"
default="$(gh api "repos/$repo" --jq .default_branch)"
if [[ "$base" != "$default" ]]; then
  echo "skipped: not merged into $default"
  exit 0
fi

sha="$(gh api "repos/$repo/pulls/$number" --jq .merge_commit_sha)"
if [[ -z "$sha" || "$sha" == null ]]; then
  echo "failed: no merge commit"
  exit 1
fi

# A repo with no package.json at the merge commit is not a Rein program.
if ! content="$(gh api "repos/$repo/contents/package.json?ref=$sha" \
  --jq .content 2>"$errs")"; then
  if grep -q 'HTTP 404' "$errs"; then
    echo "skipped: not a rein program"
    exit 0
  fi
  echo "failed: read package.json: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

pkg="$(printf '%s' "$content" | base64 -d)"
facts="$(node -e '
  const p = JSON.parse(require("fs").readFileSync(0, "utf8"));
  const files = Array.isArray(p.files) ? p.files : [];
  const rein = Boolean(p.engines && p.engines.rein) ||
    files.some((f) => String(f).endsWith(".rein"));
  console.log(rein ? "rein" : "other");
  console.log(p.version || "");
' <<<"$pkg")"
if [[ "$(sed -n 1p <<<"$facts")" != rein ]]; then
  echo "skipped: not a rein program"
  exit 0
fi
version="$(sed -n 2p <<<"$facts")"
if [[ -z "$version" ]]; then
  echo "failed: no version in package.json"
  exit 1
fi
tag="v$version"

# A 404 means the tag is free; any other error stops the release.
if gh api "repos/$repo/git/ref/tags/$tag" >/dev/null 2>"$errs"; then
  echo "skipped: tag $tag exists"
  exit 0
fi
if ! grep -q 'HTTP 404' "$errs"; then
  echo "failed: read tag $tag: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

if ! gh api "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$sha" \
  >/dev/null 2>"$errs"; then
  echo "failed: create tag $tag: $(tr '\n' ' ' <"$errs")"
  exit 1
fi
echo "tagged: $tag on $sha"

# The install exit code decides. A failed install leaves the tag in place.
if ! rein install -g "github:$repo#$tag" >/dev/null 2>&1; then
  echo "failed: tag $tag created; install it by hand: rein install -g github:$repo#$tag"
  exit 1
fi
echo "installed: $tag"
echo "released: $tag"
