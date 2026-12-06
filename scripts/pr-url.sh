#!/usr/bin/env bash
# Print the full URL of a PR given as a URL or as owner/repo#N.
# Anything else prints nothing and exits 2.
# Usage: pr-url.sh <pr-url | owner/repo#N>
# A name starts with a letter or digit, so `.` and `..` are not names.
if [[ "${1:-}" =~ ^https://github\.com/([A-Za-z0-9][A-Za-z0-9_.-]*)/([A-Za-z0-9][A-Za-z0-9_.-]*)/pull/([0-9]+)/?$ ]] ||
  [[ "${1:-}" =~ ^([A-Za-z0-9][A-Za-z0-9_.-]*)/([A-Za-z0-9][A-Za-z0-9_.-]*)#([0-9]+)$ ]]; then
  echo "https://github.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pull/${BASH_REMATCH[3]}"
  exit 0
fi
exit 2
