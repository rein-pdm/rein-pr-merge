#!/usr/bin/env bash
# Print the five trailer lines that name who merged a PR: Merged-By-Agent,
# Merged-By-Model, Merged-By-Session, Merged-By-OS and Merged-By-Host.
# Usage: merger-identity.sh (no arguments)
# Reads PR_MERGE_AGENT, PR_MERGE_MODEL and PR_MERGE_SESSION (else CLAUDE_SESSION_ID).
# A value that is missing or fails the check prints unverified. The merge goes on.
# A non-empty PR_MERGE_* variable wins over the argument that merge-record.sh gives.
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
field Host "$(hostname 2>/dev/null || true)"
