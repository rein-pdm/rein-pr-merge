#!/usr/bin/env bash
# Print true only when the pull request <pr-url> belongs to rein-lang/rein,
# else false. The owner and repo are compared without case, as GitHub does.
# Exits 2 when the link is not a GitHub pull request link.
# Usage: is-language-repo.sh <pr-url>
url_re='^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$'
if [[ ! "${1:-}" =~ $url_re ]]; then
  echo "usage: is-language-repo.sh <pr-url>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
if [[ "${repo,,}" == "rein-lang/rein" ]]; then
  echo true
else
  echo false
fi
