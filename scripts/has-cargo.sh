#!/usr/bin/env bash
# Print true when the merge commit of the pull request <pr-url> has a Cargo.toml
# at its root, else false. A repo with no Cargo.toml has no crate to check, so
# verify-release.sh does not run for it. Exits 2 when the link is not a GitHub
# pull request link, and 1 when GitHub cannot be read.
# Usage: has-cargo.sh <pr-url | owner/repo#N>
# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: has-cargo.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"
errs="$(mktemp)"
trap 'rm -f "$errs"' EXIT
if ! sha="$(gh api "repos/$repo/pulls/$number" --jq .merge_commit_sha 2>"$errs")"; then
  echo "error: read PR: $(tr '\n' ' ' <"$errs")" >&2
  exit 1
fi
if [[ -z "$sha" || "$sha" == null ]]; then
  echo "error: no merge commit" >&2
  exit 1
fi
if gh api "repos/$repo/contents/Cargo.toml?ref=$sha" --jq .name >/dev/null 2>"$errs"; then
  echo true
elif grep -q 'HTTP 404' "$errs"; then
  echo false
else
  echo "error: read Cargo.toml: $(tr '\n' ' ' <"$errs")" >&2
  exit 1
fi
