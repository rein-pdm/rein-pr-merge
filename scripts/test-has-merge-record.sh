#!/usr/bin/env bash
# Check has-merge-record.sh with a fake gh: a record on the PR, a record of
# another PR, a record by another account, no record, an unreadable read with
# its error, and a bad link.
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

# check <name> <want> <comments file> [fail]
check() {
  name=$1 want=$2 comments=$3
  out=$(PATH="$tmp/bin:$PATH" FAKE_GH_COMMENTS="$comments" \
    FAKE_GH_FAIL="${4:-}" bash scripts/has-merge-record.sh "${REF:-$PR}" 2>/dev/null)
  if [ "$out" = "$want" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want $want, got: $out"; fail=1
  fi
}

record=$tmp/record.jsonl
printf '%s\n' \
  '{"body":"🤖 Merge record\n\n**What**\n- PR: https://github.com/owner/repo/pull/1\n- Merge commit: `abc`","user":{"login":"agent-user"}}' \
  >"$record"
check "a merge record of the PR by this account is recorded" \
  '{"state":"recorded","error":"-"}' "$record"
REF=owner/repo#1 check "a short ref reads like the URL" '{"state":"recorded","error":"-"}' "$record"

other=$tmp/other.jsonl
printf '%s\n' \
  '{"body":"🤖 Merge record\n\n**What**\n- PR: https://github.com/owner/repo/pull/12","user":{"login":"agent-user"}}' \
  >"$other"
check "a record of pull 12 is not pull 1" \
  '{"state":"missing","error":"-"}' "$other"

by_other=$tmp/by_other.jsonl
printf '%s\n' \
  '{"body":"🤖 Merge record\n\n**What**\n- PR: https://github.com/owner/repo/pull/1","user":{"login":"someone-else"}}' \
  >"$by_other"
check "a record posted by another account is missing" \
  '{"state":"missing","error":"-"}' "$by_other"

plain=$tmp/plain.jsonl
printf '%s\n' \
  '{"body":"🤖 Claimed by agent","user":{"login":"agent-user"}}' \
  '{"body":"Notes say - PR: https://github.com/owner/repo/pull/1","user":{"login":"agent-user"}}' \
  >"$plain"
check "a comment that only names the PR is missing" \
  '{"state":"missing","error":"-"}' "$plain"

empty=$tmp/empty.jsonl
: >"$empty"
check "no comments means missing" '{"state":"missing","error":"-"}' "$empty"
check "a failed read is unreadable with the gh error" \
  '{"state":"unreadable","error":"gh: HTTP 500 Server Error"}' "$empty" yes

out=$(bash scripts/has-merge-record.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
