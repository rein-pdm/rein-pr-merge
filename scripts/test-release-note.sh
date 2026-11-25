#!/bin/sh
# Check release-note.sh with a fake gh: a release comment after the last
# claim, a release from an earlier run before a new claim, a release by
# someone else, and an unreadable read with its error.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
if [ "${FAKE_GH_FAIL:-}" = yes ]; then
  echo "gh: HTTP 500 Server Error" >&2
  exit 1
fi
case "$*" in
  "api user"*) echo "agent-user" ;;
  *) cat "$FAKE_GH_COMMENTS" ;;
esac
EOF2
chmod +x "$tmp/bin/gh"
PR=https://github.com/owner/repo/pull/1

# check <name> <want> <comments file> [fail]
check() {
  name=$1 want=$2 comments=$3
  out=$(PATH="$tmp/bin:$PATH" FAKE_GH_COMMENTS="$comments" \
    FAKE_GH_FAIL="${4:-}" sh scripts/release-note.sh "$PR" 2>/dev/null)
  if [ "$out" = "$want" ]; then echo "ok   $name"; else
    echo "FAIL $name: want $want, got: $out"; fail=1; fi
}

after=$tmp/after.jsonl
printf '%s\n' \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  '{"body":"🤖 Released by agent","created_at":"2026-11-25T11:00:00Z","user":{"login":"agent-user"}}' \
  >"$after"
check "a release after the last claim is recorded" \
  '{"state":"recorded","error":"-"}' "$after"

before=$tmp/before.jsonl
printf '%s\n' \
  '{"body":"🤖 Released by agent","created_at":"2026-11-24T11:00:00Z","user":{"login":"agent-user"}}' \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  >"$before"
check "a release before a newer claim is missing" \
  '{"state":"missing","error":"-"}' "$before"

other=$tmp/other.jsonl
printf '%s\n' \
  '{"body":"🤖 Released by someone","created_at":"2026-11-25T11:00:00Z","user":{"login":"other-user"}}' \
  >"$other"
check "a release by another account is missing" \
  '{"state":"missing","error":"-"}' "$other"

empty=$tmp/empty.jsonl
: >"$empty"
check "no comments means missing" '{"state":"missing","error":"-"}' "$empty"
check "a failed read is unreadable with the gh error" \
  '{"state":"unreadable","error":"gh: HTTP 500 Server Error"}' "$empty" yes

out=$(sh scripts/release-note.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
