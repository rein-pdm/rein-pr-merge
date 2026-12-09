#!/usr/bin/env bash
# Check that a Rust release is complete: a GitHub release with a body for the
# tag, and a crates.io readme for each crate at the tag's version. Polls until
# both hold or the wait ends. Warn-only: the exit code is always 0.
# Usage: verify-release.sh <owner/repo> <tag> <crate...>
# Prints one line: verified | gap: <what is missing>
# Env: VERIFY_TIMEOUT (seconds, default 300), VERIFY_INTERVAL (default 15).
if [ $# -lt 3 ]; then
  echo "usage: verify-release.sh <owner/repo> <tag> <crate...>" >&2
  exit 2
fi
repo=$1 tag=$2
shift 2
ver=${tag#v}
deadline=$((SECONDS + ${VERIFY_TIMEOUT:-300}))

gaps() {
  local body c
  body=$(timeout 30 gh release view "$tag" -R "$repo" --json body --jq .body 2>/dev/null)
  [ -n "${body//[[:space:]]/}" ] || printf '%s; ' "no GitHub release body for $tag"
  for c in "$@"; do
    curl -fsSL --max-time 30 -A "verify-release" "https://crates.io/api/v1/crates/$c/$ver/readme" 2>/dev/null |
      grep -q '[^[:space:]]' || printf '%s; ' "no crates.io readme for $c $ver"
  done
}

while :; do
  g=$(gaps "$@")
  [ -z "$g" ] && { echo verified; exit 0; }
  [ "$SECONDS" -ge "$deadline" ] && break
  sleep "${VERIFY_INTERVAL:-15}"
done
echo "gap: ${g%; }"
exit 0
