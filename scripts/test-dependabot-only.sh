#!/bin/sh
# Offline checks of scripts/dependabot-only.sh. A stub gh on PATH answers from
# FAKE_* variables and runs the --jq filter with the real jq, so no GitHub call
# is made and the filters are checked too.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$LOG"
for e; do :; done
case "$*" in
  "api user "*)
    [[ "$FAKE_FAIL" == user ]] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_LOGIN" ;;
  "api --paginate repos/"*"/commits "*)
    [[ "$FAKE_FAIL" == commits ]] && { echo "gh: HTTP 500" >&2; exit 1; }
    n=0
    while IFS= read -r page; do
      jq -r "$e" <<<"$page" || exit 1
      n=$((n + 1))
      if [[ "$FAKE_FAIL" == partial && $n == 1 ]]; then echo "gh: HTTP 502" >&2; exit 1; fi
    done < <(jq -c '.[]' <<<"$FAKE_PAGES")
    exit 0 ;;
  "api repos/"*"/pulls/"*)
    [[ "$FAKE_FAIL" == pr ]] && { echo "gh: HTTP 500" >&2; exit 1; }
    jq -r "$e" <<<"$FAKE_PR" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

MINE=https://github.com/me/app/pull/7
WORK=https://github.com/acme/app/pull/7
DEP_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":2,"head":{"sha":"sha2"}}'
# commit <sha> <author login> <author type> <committer login> <verified>
commit() {
  printf '{"sha":"%s","author":{"login":"%s","type":"%s"},"committer":{"login":"%s","type":"%s"},"commit":{"verification":{"verified":%s}}}' \
    "$1" "$2" "$3" "$4" "$5" "$6"
}
DEP=$(commit sha1 'dependabot[bot]' Bot web-flow User true)
ME=$(commit sha2 me User me User false)
PAIR="[[$DEP,$ME]]"

# check <name> <want output> <want exit> <url> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me \
    FAKE_PR="$DEP_PR" FAKE_PAGES="$PAIR" FAKE_FAIL=none \
    "$@" bash scripts/dependabot-only.sh "$url" 2>/dev/null)
  code=$?
  if [ "$out" = "$want" ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got '$out' exit $code"
    fail=1
  fi
}

check "a Dependabot PR with its own and the agent's commits is true" true 0 "$MINE"
check "a short ref of this repo is true" true 0 "me/app#7"
check "a PR by a user named dependabot (type User) is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot","type":"User"},"commits":2,"head":{"sha":"sha2"}}'
check "a PR by dependabot-bot[bot] is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot-bot[bot]","type":"Bot"},"commits":2,"head":{"sha":"sha2"}}'
check "a PR by a human is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"bob","type":"User"},"commits":2,"head":{"sha":"sha2"}}'
check "a commit by a user named dependabot (type User) is false" false 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 dependabot Bot web-flow User true),$ME]]"
check "a commit by dependabot-bot[bot] is false" false 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 'dependabot-bot[bot]' Bot web-flow User true),$ME]]"
check "a foreign commit is false" false 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 bob User bob User true)]]"
check "a foreign committer on a commit by the agent is false" false 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 me User bob User false)]]"
check "an unverified Dependabot commit is false" false 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 'dependabot[bot]' Bot web-flow User false),$ME]]"
check "an unverified web-flow commit is false" false 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 me User web-flow User false)]]"
check "a null author is false" false 0 "$MINE" \
  FAKE_PAGES="[[$DEP,{\"sha\":\"sha2\",\"author\":null,\"committer\":{\"login\":\"me\",\"type\":\"User\"},\"commit\":{\"verification\":{\"verified\":false}}}]]"
check "an unverified commit by the agent is true (a known limit)" true 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$ME]]"
check "a count mismatch is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":3,"head":{"sha":"sha2"}}'
check "a zero commit count is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":0,"head":{"sha":"sha2"}}'
check "a head mismatch is false" false 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":2,"head":{"sha":"other"}}'
check "an empty pull list is false" false 0 "$MINE" FAKE_PAGES='[]'
check "a failed PR read is false" false 0 "$MINE" FAKE_FAIL=pr
check "a failed user read is false" false 0 "$MINE" FAKE_FAIL=user
check "an empty user login is false" false 0 "$MINE" FAKE_LOGIN=
check "a failed commits read is false" false 0 "$MINE" FAKE_FAIL=commits
check "a partial paginate read then a failure is false" false 0 "$MINE" \
  FAKE_FAIL=partial \
  FAKE_PAGES="[[$DEP],[$ME]]"
check "a PR that is not parsed is false" false 0 "$MINE" FAKE_PR='not json'
check "a bad ref prints nothing, exit 2" "" 2 "o/r#x"
check "a link that is not parsed prints nothing, exit 2" "" 2 \
  https://example.invalid/x

# A PR with 120 commits: the same gh calls as a short PR, and true.
many=""
i=1
while [ "$i" -le 120 ]; do
  many="$many${many:+,}$(commit "s$i" 'dependabot[bot]' Bot web-flow User true)"
  i=$((i + 1))
done
big_pr='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":120,"head":{"sha":"s120"}}'
check "a PR with 120 commits is true" true 0 "$MINE" \
  FAKE_PR="$big_pr" FAKE_PAGES="[[$many]]"
: >"$tmp/log"
env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me FAKE_PR="$big_pr" \
  FAKE_PAGES="[[$many]]" FAKE_FAIL=none \
  bash scripts/dependabot-only.sh "$MINE" >/dev/null 2>&1
calls=$(wc -l <"$tmp/log" | tr -d ' ')
if [ "$calls" = 3 ]; then
  echo "ok   a PR with 120 commits makes 3 gh calls"
else
  echo "FAIL a PR with 120 commits: want 3 gh calls, got $calls"; fail=1
fi

if [ "$fail" = 0 ]; then
  echo "all dependabot-only checks passed"
fi
exit "$fail"
