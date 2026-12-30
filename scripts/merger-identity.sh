#!/usr/bin/env bash
# Print the five trailer lines that name who merged a PR: Merged-By-Agent,
# Merged-By-Model, Merged-By-Session, Merged-By-OS and Merged-By-Host.
# Usage: merger-identity.sh [owner/repo]
# With owner/repo, the Host line names the machine only when the repo is private
# or internal. A public repo, or a visibility that cannot be read, prints
# redacted: machine names are private, and a commit keeps them forever.
# Reads PR_MERGE_AGENT, PR_MERGE_MODEL and PR_MERGE_SESSION (else CLAUDE_SESSION_ID).
# A value that is missing or fails the check prints unverified. The merge goes on.
# A non-empty PR_MERGE_* variable wins over the argument the caller gives.
set -uo pipefail

# The check: 1 to 80 characters of letters, digits and ._:/() -. A ": " (a second
# trailer) fails it.
re='^[A-Za-z0-9._:/() -]{1,80}$'
# field KEY VALUE: one line. The check reads the whole value, so a newline fails it.
field() {
  local v="$2"
  if [[ ! $v =~ $re || $v == *": "* ]]; then
    v=unverified
  fi
  echo "Merged-By-$1: $v"
}

field Agent "${PR_MERGE_AGENT:-}"
field Model "${PR_MERGE_MODEL:-}"
field Session "${PR_MERGE_SESSION:-${CLAUDE_SESSION_ID:-}}"
# OS is uname -sr; Host is hostname.
field OS "$(uname -sr 2>/dev/null || true)"
host="$(hostname 2>/dev/null || true)"
if [[ -n "${1:-}" ]]; then
  if ! vis="$(gh repo view "$1" --json visibility --jq .visibility 2>&1)"; then
    echo "merger-identity: gh repo view $1 failed, host redacted: $vis" >&2
    vis=
  fi
  [[ $vis == PRIVATE || $vis == INTERNAL ]] || host=redacted
fi
field Host "$host"
