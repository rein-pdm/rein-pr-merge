#!/bin/sh
# Offline checks of author_gate/dependabot-only.sh. A stub gh on PATH answers from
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
  "api --paginate -X GET repos/"*"/activity "*)
    [[ "$FAKE_FAIL" == activity ]] && { echo "gh: HTTP 500" >&2; exit 1; }
    while IFS= read -r page; do
      jq -r "$e" <<<"$page" || exit 1
    done < <(jq -c '.[]' <<<"$FAKE_ACT")
    exit 0 ;;
  "api repos/"*"/pulls/"*)
    [[ "$FAKE_FAIL" == pr ]] && { echo "gh: HTTP 500" >&2; exit 1; }
    jq -r "$e" <<<"$FAKE_PR" ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

MINE=https://github.com/me/app/pull/7
DEP_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":2,"head":{"sha":"sha2","ref":"dependabot/npm/x"}}'
# commit <sha> <author login> <author type> <committer login> <committer type> <verified>
commit() {
  printf '{"sha":"%s","author":{"login":"%s","type":"%s"},"committer":{"login":"%s","type":"%s"},"commit":{"verification":{"verified":%s}}}' \
    "$1" "$2" "$3" "$4" "$5" "$6"
}
# push <after sha> <actor login> <actor type>
push() {
  printf '{"after":"%s","actor":{"login":"%s","type":"%s"}}' "$1" "$2" "$3"
}
DEP=$(commit sha1 'dependabot[bot]' Bot web-flow User true)
ME=$(commit sha2 me User me User false)
PAIR="[[$DEP,$ME]]"
PUSHES="[[$(push sha2 me User),$(push sha1 'dependabot[bot]' Bot)]]"

# check <name> <want word> <want exit> <url> [VAR=value ...]
# The stdout must be one JSON line with the word. A word other than none prints
# one stderr line, with the run code; none prints nothing on stderr.
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me \
    FAKE_PR="$DEP_PR" FAKE_PAGES="$PAIR" FAKE_ACT="$PUSHES" FAKE_FAIL=none \
    "$@" bash author_gate/dependabot-only.sh "$url" >"$tmp/out" 2>"$tmp/err"
  code=$?
  word=$(jq -r .failure "$tmp/out" 2>/dev/null)
  lines=$(wc -l <"$tmp/out" | tr -d ' ')
  errs=$(wc -l <"$tmp/err" | tr -d ' ')
  err_ok=1
  if [ "$want" = none ]; then
    [ "$errs" = 0 ] || err_ok=0
  else
    [ "$errs" = 1 ] && grep -q "^dependabot-only: $want: .*\. Run code: ." "$tmp/err" || err_ok=0
    # The run code is in the JSON detail too, not only on stderr.
    jq -r .detail "$tmp/out" 2>/dev/null | grep -q "\. Run code: ." || err_ok=0
  fi
  if [ "$word" = "$want" ] && [ "$code" = "$want_code" ] && [ "$lines" = 1 ] && [ "$err_ok" = 1 ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got '$word' exit $code, lines $lines, stderr lines $errs"
    fail=1
  fi
}

check "a Dependabot PR with its own and the agent's commits is none" none 0 "$MINE"
check "a short ref of this repo is none" none 0 "me/app#7"
check "a PR by a user named dependabot (type User) is not_dependabot" not_dependabot 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot","type":"User"},"commits":2,"head":{"sha":"sha2","ref":"b"}}'
check "a PR by dependabot-bot[bot] is not_dependabot" not_dependabot 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot-bot[bot]","type":"Bot"},"commits":2,"head":{"sha":"sha2","ref":"b"}}'
check "a PR by a human is not_dependabot" not_dependabot 0 "$MINE" \
  FAKE_PR='{"user":{"login":"bob","type":"User"},"commits":2,"head":{"sha":"sha2","ref":"b"}}'
check "a commit by a user named dependabot (type User) is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 dependabot Bot web-flow User true),$ME]]"
check "a commit by dependabot-bot[bot] is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 'dependabot-bot[bot]' Bot web-flow User true),$ME]]"
check "a foreign commit is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 bob User bob User true)]]"
check "a foreign committer on a commit by the agent is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 me User bob User false)]]"
check "an unverified Dependabot commit is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$(commit sha1 'dependabot[bot]' Bot web-flow User false),$ME]]"
check "an unverified web-flow commit is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$(commit sha2 me User web-flow User false)]]"
check "a null author is rejected" rejected 0 "$MINE" \
  FAKE_PAGES="[[$DEP,{\"sha\":\"sha2\",\"author\":null,\"committer\":{\"login\":\"me\",\"type\":\"User\"},\"commit\":{\"verification\":{\"verified\":false}}}]]"
check "an unverified commit by the agent is none (a known limit)" none 0 "$MINE" \
  FAKE_PAGES="[[$DEP,$ME]]"
check "a count mismatch is rejected" rejected 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":3,"head":{"sha":"sha2","ref":"b"}}'
check "a zero commit count is read_failed" read_failed 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":0,"head":{"sha":"sha2","ref":"b"}}'
check "a head mismatch is rejected" rejected 0 "$MINE" \
  FAKE_PR='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":2,"head":{"sha":"other","ref":"b"}}'
check "an empty pull list is rejected" rejected 0 "$MINE" FAKE_PAGES='[]'
check "a failed PR read is read_failed" read_failed 0 "$MINE" FAKE_FAIL=pr
check "a failed user read is read_failed" read_failed 0 "$MINE" FAKE_FAIL=user
check "an empty user login is read_failed" read_failed 0 "$MINE" FAKE_LOGIN=
check "a failed commits read is read_failed" read_failed 0 "$MINE" FAKE_FAIL=commits
check "a partial paginate read then a failure is read_failed" read_failed 0 "$MINE" \
  FAKE_FAIL=partial \
  FAKE_PAGES="[[$DEP],[$ME]]"
check "a failed activity read is read_failed" read_failed 0 "$MINE" FAKE_FAIL=activity
check "an empty push list is rejected" rejected 0 "$MINE" FAKE_ACT='[]'
check "a spoofed commit by you, pushed by bob, is rejected" rejected 0 "$MINE" \
  FAKE_ACT="[[$(push sha2 bob User),$(push sha1 'dependabot[bot]' Bot)]]"
check "an older push by bob on the branch is rejected" rejected 0 "$MINE" \
  FAKE_ACT="[[$(push sha2 me User),$(push sha1 bob User)]]"
check "a newest push that is not the head is rejected" rejected 0 "$MINE" \
  FAKE_ACT="[[$(push sha1 'dependabot[bot]' Bot),$(push sha2 me User)]]"
check "a PR that is not parsed is read_failed" read_failed 0 "$MINE" FAKE_PR='not json'
check "a bad ref is bad_ref, exit 2" bad_ref 2 "o/r#x"
check "a link that is not parsed is bad_ref, exit 2" bad_ref 2 \
  https://example.invalid/x

# A PR with 120 commits: the same gh calls as a short PR, and none.
many=""
i=1
while [ "$i" -le 120 ]; do
  many="$many${many:+,}$(commit "s$i" 'dependabot[bot]' Bot web-flow User true)"
  i=$((i + 1))
done
big_pr='{"user":{"login":"dependabot[bot]","type":"Bot"},"commits":120,"head":{"sha":"s120","ref":"b"}}'
BIG_ACT="[[$(push s120 me User),$(push s1 'dependabot[bot]' Bot)]]"
check "a PR with 120 commits is none" none 0 "$MINE" \
  FAKE_PR="$big_pr" FAKE_PAGES="[[$many]]" FAKE_ACT="$BIG_ACT"
: >"$tmp/log"
env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_LOGIN=me FAKE_PR="$big_pr" \
  FAKE_PAGES="[[$many]]" FAKE_ACT="$BIG_ACT" FAKE_FAIL=none \
  bash author_gate/dependabot-only.sh "$MINE" >/dev/null 2>&1
calls=$(wc -l <"$tmp/log" | tr -d ' ')
if [ "$calls" = 4 ]; then
  echo "ok   a PR with 120 commits makes 4 gh calls"
else
  echo "FAIL a PR with 120 commits: want 4 gh calls, got $calls"; fail=1
fi

# Every finish word of the script is a failure word of failure.struct.rein.
for w in $(grep -o 'finish [a-z_][a-z_]*' author_gate/dependabot-only.sh | awk '{print $2}' | sort -u); do
  if grep -q "\"$w\"" author_gate/failure.struct.rein; then
    echo "ok   finish word $w is in failure.struct.rein"
  else
    echo "FAIL finish word $w is missing from failure.struct.rein"; fail=1
  fi
done

if [ "$fail" = 0 ]; then
  echo "all dependabot-only checks passed"
fi
exit "$fail"
