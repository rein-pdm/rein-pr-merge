#!/usr/bin/env bash
# Print centy-only when every changed file of a fideslayer/.centy pull request
# is a Centy record or one of its three config files. Print normal otherwise:
# another repo, no changed file, or a failed read. Fail closed: normal takes
# the review and approval path. Usage: centy-only.sh <pr-url | owner/repo#N>
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
if ! url="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: centy-only.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
repo="${url#https://github.com/}"
repo="${repo%/pull/*}"
number="${url##*/}"

if [[ "$repo" != "fideslayer/.centy" ]]; then
  echo normal
  exit 0
fi
if ! files="$(gh api --paginate "repos/$repo/pulls/$number/files" --jq '.[].filename' 2>/dev/null)"; then
  echo normal
  exit 0
fi
if [[ -z "$files" ]]; then
  echo normal
  exit 0
fi
while IFS= read -r file; do
  case "$file" in
    epics/*|issues/*|docs/*|comments/*|user_stories/*|templates/*|archived/*|links/*) ;;
    config.json|organization.json|.centy-manifest.json) ;;
    *)
      echo normal
      exit 0
      ;;
  esac
done <<< "$files"
echo centy-only
