#!/usr/bin/env bash
# Check pr-state.sh with a fake gh: each state, an unreadable read with its
# error, an unknown state, and a bad link.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
# Only the PR state read is expected: the same args for a URL and owner/repo#N.
if [ "$*" != "pr view 1 --repo owner/repo --json state --jq .state" ]; then
  echo "bad args: $*" >&2
  exit 9
fi
if [ "${FAKE_GH_FAIL:-}" = yes ]; then
  echo "gh: HTTP 502 Bad Gateway" >&2
  exit 1
fi
echo "$FAKE_GH_STATE"
EOF2
chmod +x "$tmp/bin/gh"
PR=https://github.com/owner/repo/pull/1

# check <name> <want> <state> [fail]
check() {
  name=$1 want=$2
  out=$(PATH="$tmp/bin:$PATH" FAKE_GH_STATE="$3" FAKE_GH_FAIL="${4:-}" \
    bash scripts/pr-state.sh "${REF:-$PR}" 2>/dev/null)
  if [ "$out" = "$want" ]; then echo "ok   $name"; else
    echo "FAIL $name: want $want, got: $out"; fail=1; fi
}
check "an open PR is open" '{"state":"open","error":"-"}' OPEN
check "a merged PR is merged" '{"state":"merged","error":"-"}' MERGED
check "a closed PR is closed" '{"state":"closed","error":"-"}' CLOSED
check "a failed read is unreadable with the gh error" \
  '{"state":"unreadable","error":"gh: HTTP 502 Bad Gateway"}' X yes
check "an unknown state is unreadable" \
  '{"state":"unreadable","error":"unknown state DRAFTED"}' DRAFTED

REF=owner/repo#1 check "a short ref reads like the URL" '{"state":"open","error":"-"}' OPEN
out=$(bash scripts/pr-state.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
