#!/bin/sh
# Offline checks of scripts/trusted-author.sh. A stub gh on PATH answers from
# FAKE_* variables, so no GitHub call is made. The people.json content goes
# through the real jq and base64.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "api user --jq .login")
    [ "$FAKE_FAIL" = user ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_LOGIN" ;;
  "pr view "*)
    [ "$FAKE_FAIL" = pr ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_AUTHOR" ;;
  "search prs "*)
    [ "$FAKE_FAIL" = search ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_MERGED" ;;
  "api repos/"*"/people/contents/people.json "*)
    [ "$FAKE_FAIL" = people ] && { echo "gh: Not Found" >&2; exit 1; }
    printf '%s' "$FAKE_PEOPLE" | base64 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

MINE=https://github.com/me/app/pull/7
WORK=https://github.com/acme/app/pull/7
NOBODY='{"people":[]}'
TRUSTED='{"people":[{"github":"Bob","trusted":true}]}'
UNTRUSTED='{"people":[{"github":"bob","trusted":false}]}'

# check <name> <want output> <want exit> <url> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me \
    FAKE_AUTHOR=bob FAKE_MERGED=0 FAKE_PEOPLE="$NOBODY" FAKE_FAIL=none \
    "$@" bash scripts/trusted-author.sh "$url" 2>/dev/null)
  code=$?
  if [ "$out" = "$want" ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got '$out' exit $code"
    fail=1
  fi
}

check "workplace owner is false" false 0 "$WORK"
check "personal repo with a merged PR is true" true 0 "$MINE" FAKE_MERGED=1
check "personal repo owner matches case-insensitively" true 0 \
  https://github.com/ME/app/pull/7 FAKE_MERGED=1
check "personal repo with a trusted person is true" true 0 "$MINE" \
  FAKE_PEOPLE="$TRUSTED"
check "trusted match ignores author case" true 0 "$MINE" \
  FAKE_PEOPLE="$TRUSTED" FAKE_AUTHOR=BOB
check "trusted false and no merged PR is false" false 0 "$MINE" \
  FAKE_PEOPLE="$UNTRUSTED"
check "no merged PR and no people entry is false" false 0 "$MINE"
check "a failed user read is false" false 0 "$MINE" FAKE_FAIL=user
check "a failed PR read is false" false 0 "$MINE" FAKE_FAIL=pr
check "a failed merged search is false" false 0 "$MINE" FAKE_FAIL=search \
  FAKE_PEOPLE="$TRUSTED"
check "a failed people read is false" false 0 "$MINE" FAKE_FAIL=people
check "an empty author is false" false 0 "$MINE" FAKE_AUTHOR= FAKE_MERGED=1
check "a link that is not parsed prints nothing, exit 2" "" 2 \
  https://example.invalid/x
check "a bad ref prints nothing, exit 2" "" 2 "o/r#x"
check "a short ref of another owner is false" false 0 "o/r#7"
check "a short ref of this account is true" true 0 "me/app#7" FAKE_MERGED=1
# A workplace or failed check never reads the people repo as a yes.
: >"$tmp/log"
env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me FAKE_AUTHOR=bob \
  FAKE_MERGED=0 FAKE_PEOPLE="$TRUSTED" FAKE_FAIL=none \
  bash scripts/trusted-author.sh "$WORK" >/dev/null 2>&1
if grep -q 'people' "$tmp/log"; then
  echo "FAIL a workplace owner never reads the people repo"; fail=1
else
  echo "ok   a workplace owner never reads the people repo"
fi

if [ "$fail" = 0 ]; then
  echo "all trusted author checks passed"
fi
exit "$fail"
