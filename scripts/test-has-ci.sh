#!/usr/bin/env bash
# Check has-ci.sh with a fake gh: a head with checks, a head with a commit
# status, an old head with no checks while other PR heads have checks, a fresh
# head with no checks (repo-wide fallback, both ways), a repo with no
# workflows, an API error, and a bad link.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
case "$*" in
  *contents/.github/workflows*)
    if [ "${FAKE_WF:-yes}" = no ]; then
      echo "gh: Not Found (HTTP 404)" >&2
      exit 1
    fi
    echo '[]' ;;
  *base.ref*) echo main ;;
  *head.sha*) echo "$FAKE_HEAD" ;;
  *check-suites*)
    if [ "${FAKE_FAIL:-}" = suites ]; then
      echo "gh: HTTP 502 Bad Gateway" >&2
      exit 1
    fi
    echo "$FAKE_SUITES" ;;
  *statuses*length*) echo "$FAKE_STATUSES" ;;
  *statuses*) echo "" ;;
  *check-runs*) echo "$FAKE_RUNS" ;;
  *pulls?state=all*) echo "$FAKE_PR_SHAS" ;;
  *committer.date*) echo "$FAKE_COMMITTED" ;;
  *) echo "stub: unrouted $*" >&2; exit 1 ;;
esac
EOF2
chmod +x "$tmp/bin/gh"
PR=https://github.com/owner/repo/pull/1
HEAD_SHA=1111111111111111111111111111111111111111
OLD=$(date -u -d '2 hours ago' +%Y-%m-%dT%H:%M:%SZ)
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# check <name> <want> [FAKE_VAR=value ...]: the defaults are a head with no
# checks and an old commit; the extra pairs override them.
check() {
  name=$1 want=$2
  shift 2
  out=$(env PATH="$tmp/bin:$PATH" FAKE_HEAD="$HEAD_SHA" FAKE_PR_SHAS="$HEAD_SHA" \
    FAKE_SUITES=0 FAKE_STATUSES=0 FAKE_RUNS= FAKE_WF=yes FAKE_COMMITTED="$OLD" \
    "$@" bash scripts/has-ci.sh "${REF:-$PR}" 2>/dev/null)
  if [ "$out" = "$want" ]; then echo "ok   $name"; else
    echo "FAIL $name: want $want, got: $out"; fail=1; fi
}
check "a head with check runs is true" true FAKE_SUITES=1
check "a head with a commit status is true" true FAKE_STATUSES=1
check "an old head with no checks is false, even when another head has checks" \
  false FAKE_RUNS=success
check "a fresh head with no checks falls back to the repo: checks elsewhere" \
  true FAKE_RUNS=success FAKE_COMMITTED="$NOW"
check "a fresh head with no checks falls back to the repo: no checks" \
  false FAKE_COMMITTED="$NOW"
check "a repo with no workflows is false" false FAKE_WF=no FAKE_SUITES=1

out=$(env PATH="$tmp/bin:$PATH" FAKE_HEAD="$HEAD_SHA" FAKE_FAIL=suites \
  bash scripts/has-ci.sh "${REF:-$PR}" 2>/dev/null); status=$?
if [ "$status" -ne 0 ] && [ -z "$out" ]; then
  echo "ok   an API error on the head is nonzero with no stdout"
else
  echo "FAIL an API error on the head: status $status, out: $out"; fail=1
fi

REF=owner/repo#1 check "a short ref reads like the URL" true FAKE_SUITES=1
out=$(bash scripts/has-ci.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
