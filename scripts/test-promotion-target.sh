#!/bin/sh
# Offline checks of scripts/promotion-target.sh. A stub gh on PATH answers from
# FAKE_* variables and logs each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "pr view "*)
    [ "$FAKE_PR_FAIL" = true ] && { echo "gh: HTTP 502" >&2; exit 1; }
    printf '%s\n' "$FAKE_PR" ;;
  *"/infrastructure/contents/"*)
    case "$FAKE_DIGESTS" in
      404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      500) echo "gh: HTTP 500" >&2; exit 1 ;;
    esac
    printf '%s\n' "$FAKE_DIGESTS" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

SHA=0123456789abcdef0123456789abcdef01234567
DIGESTS='{"image_digests":{"registry":"eu.example/prod/registry@sha256:aaa","other":"eu.example/prod/other@sha256:bbb"}}'
PR=https://github.com/o/registry/pull/7

# run <url> [VAR=value ...]: run the script once, with the fake gh first on PATH.
run() {
  url=$1; shift
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_PR="MERGED	develop	$SHA" \
    FAKE_PR_FAIL=false FAKE_DIGESTS="$DIGESTS" "$@" \
    bash scripts/promotion-target.sh "$url" 2>&1)
  code=$?
}
# field <name> <key> <want>: the key of the JSON line holds the value.
field() {
  got=$(printf '%s\n' "$out" | jq -r ".$2" 2>/dev/null)
  if [ "$got" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: $2 is '$got', want '$3', out: $out"; fail=1; fi
}
# reason <name> <text>: the reason holds the text.
reason() {
  case $out in
    *"$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: want '$2', got: $out"; fail=1 ;;
  esac
}

run "$PR"
field "a merged develop PR of a pinned service promotes" promote true
field "the promotion names the service" service registry
field "the promotion carries the merge commit" commit "$SHA"
field "the promotion names the infra repo" infra_repo o/infrastructure
if [ "$code" = 0 ] && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ]; then
  echo "ok   the answer is one JSON line"
else
  echo "FAIL the answer is not one JSON line: $out"; fail=1
fi
has_call() {
  if grep -q -- "$1" "$tmp/log"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi
}
has_call "ref=develop" "the digests file is read from develop"

run "https://github.com/o/registry/pull/7" FAKE_PR="MERGED	main	$SHA"
field "a PR into main does not promote" promote false
reason "a PR into main names its base" "base is not develop: main"

run "https://github.com/o/other/pull/7" FAKE_PR="MERGED	develop	$SHA" FAKE_DIGESTS='{"image_digests":{"registry":"eu.example/prod/registry@sha256:aaa"}}'
field "a repo missing from the digests file does not promote" promote false
reason "a repo missing from the digests file says why" "not a deployed service"

run "$PR" FAKE_PR="OPEN	develop	-"
field "an open PR does not promote" promote false
reason "an open PR says it is not merged" "not merged"

run "$PR" FAKE_PR="MERGED	develop	-"
field "a merged PR with no merge commit does not promote" promote false

run "$PR" FAKE_DIGESTS=404
field "a repo with no digests file does not promote" promote false
reason "a missing digests file says no infra repo" "no infra repo"

run "$PR" FAKE_PR_FAIL=true
field "a gh error on the PR does not promote" promote false
reason "a gh error on the PR is unreadable" "unreadable:"
if [ "$code" = 0 ]; then echo "ok   a gh error exits 0"
else echo "FAIL a gh error exits $code"; fail=1; fi

run "$PR" FAKE_DIGESTS=500
field "a gh error on the digests file does not promote" promote false
reason "a gh error on the digests file is unreadable" "unreadable:"

run ""
if [ "$code" = 2 ] && [ -n "$out" ]; then echo "ok   no URL is a usage error"
else echo "FAIL no URL: exit $code, out: $out"; fail=1; fi
exit $fail
