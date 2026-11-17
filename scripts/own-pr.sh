#!/usr/bin/env bash
# Print true only when the author of a PR is the GitHub account gh acts as.
# Any other case prints false and exits 0: a bad URL, an API error, or an
# empty login on either side. Fail closed: no output is ever a yes.
# Usage: own-pr.sh <pr-url>
if [[ ! "${1:-}" =~ ^https://github\.com/[^/]+/[^/]+/pull/[0-9]+/?$ ]]; then
  echo "usage: own-pr.sh <pr-url>" >&2
  echo false
  exit 0
fi
author="$(gh pr view "$1" --json author --jq .author.login 2>/dev/null || true)"
me="$(gh api user --jq .login 2>/dev/null || true)"
if [[ -n "$author" && -n "$me" && "$author" == "$me" ]]; then
  echo true
else
  echo false
fi
exit 0
