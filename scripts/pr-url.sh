#!/usr/bin/env bash
# Print the full URL of a PR given as a URL or as owner/repo#N.
# Anything else prints nothing and exits 2.
# Usage: pr-url.sh <pr-url | owner/repo#N>
# An owner has no dot. A repo may start with a dot (.github), but `.` and `..` are not names.
re_url='^https://github\.com/([A-Za-z0-9_-]+)/([A-Za-z0-9_.-]+)/pull/([0-9]+)/?$'
re_short='^([A-Za-z0-9_-]+)/([A-Za-z0-9_.-]+)#([0-9]+)$'
if [[ "${1:-}" =~ $re_url ]] || [[ "${1:-}" =~ $re_short ]]; then
  owner=${BASH_REMATCH[1]} repo=${BASH_REMATCH[2]} number=${BASH_REMATCH[3]}
  [[ "$repo" =~ ^\.{1,2}$ ]] && exit 2
  echo "https://github.com/$owner/$repo/pull/$number"
  exit 0
fi
exit 2
