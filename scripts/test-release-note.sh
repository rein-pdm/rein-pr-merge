#!/usr/bin/env bash
# Check release-note.sh with a fake gh: an after-merge release after the last
# claim, an older skip note before a new claim, a skip note with no claim, a
# release by another account, and an unreadable read with its error.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/usr/bin/env bash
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
AFTER='- After-merge: https://github.com/owner/repo/pull/1'

# check <name> <want> <comments file> [fail]
check() {
  name=$1 want=$2 comments=$3
  out=$(PATH="$tmp/bin:$PATH" FAKE_GH_COMMENTS="$comments" \
    FAKE_GH_FAIL="${4:-}" bash scripts/release-note.sh "${REF:-$PR}" 2>/dev/null)
  if [ "$out" = "$want" ]; then echo "ok   $name"; else
    echo "FAIL $name: want $want, got: $out"; fail=1; fi
}

after=$tmp/after.jsonl
printf '%s\n' \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  "{\"body\":\"🤖 Released by agent\\n\\n$AFTER\",\"created_at\":\"2026-11-25T11:00:00Z\",\"user\":{\"login\":\"agent-user\"}}" \
  >"$after"
check "an after-merge release after the last claim is recorded" \
  '{"state":"recorded","error":"-"}' "$after"
REF=owner/repo#1 check "a short ref reads like the URL" '{"state":"recorded","error":"-"}' "$after"

older_skip=$tmp/older_skip.jsonl
printf '%s\n' \
  '{"body":"🤖 Released by agent\n\nSkipped: it waits for a merge order.","created_at":"2026-11-24T11:00:00Z","user":{"login":"agent-user"}}' \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  >"$older_skip"
check "an older skip note does not count, so the release posts" \
  '{"state":"missing","error":"-"}' "$older_skip"

skip_only=$tmp/skip_only.jsonl
printf '%s\n' \
  '{"body":"🤖 Released by agent\n\nSkipped: it is closed.","created_at":"2026-11-25T11:00:00Z","user":{"login":"agent-user"}}' \
  >"$skip_only"
check "a skip note with no active claim is unclaimed" \
  '{"state":"unclaimed","error":"-"}' "$skip_only"

after_before_claim=$tmp/after_before.jsonl
printf '%s\n' \
  "{\"body\":\"🤖 Released by agent\\n\\n$AFTER\",\"created_at\":\"2026-11-24T11:00:00Z\",\"user\":{\"login\":\"agent-user\"}}" \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  >"$after_before_claim"
check "an after-merge release before a newer claim is missing" \
  '{"state":"missing","error":"-"}' "$after_before_claim"

other=$tmp/other.jsonl
printf '%s\n' \
  "{\"body\":\"🤖 Released by someone\\n\\n$AFTER\",\"created_at\":\"2026-11-25T11:00:00Z\",\"user\":{\"login\":\"other-user\"}}" \
  '{"body":"🤖 Claimed by agent","created_at":"2026-11-25T10:00:00Z","user":{"login":"agent-user"}}' \
  >"$other"
check "a release by another account does not count" \
  '{"state":"missing","error":"-"}' "$other"

empty=$tmp/empty.jsonl
: >"$empty"
check "no comments means unclaimed" '{"state":"unclaimed","error":"-"}' "$empty"
check "a failed read is unreadable with the gh error" \
  '{"state":"unreadable","error":"gh: HTTP 500 Server Error"}' "$empty" yes

out=$(bash scripts/release-note.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
