#!/bin/sh
# Offline checks of scripts/delete-merged-branch.sh. A stub gh on PATH answers
# from FAKE_* variables and logs each call, so no GitHub call is made.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  *"state=open"*) printf '%s\n' "$FAKE_OPEN" ;;
  *"head.repo.full_name"*) printf '%s\n' "$FAKE_HEAD_REPO" ;;
  *" --jq .merged")
    [ "$FAKE_MERGED" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_MERGED" ;;
  *" --jq .head.ref") echo "$FAKE_REF" ;;
  *" --jq .base.ref") echo "$FAKE_BASE" ;;
  *" --jq .default_branch") echo "$FAKE_DEFAULT" ;;
  *"git/ref/heads/"*)
    case "$FAKE_REF_STATE" in
      gone) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      error) echo "gh: HTTP 500" >&2; exit 1 ;;
    esac ;;
  *"-X PATCH"*)
    [ "$FAKE_PATCH_FAIL" = true ] && { echo "gh: Validation Failed" >&2; exit 1; }
    exit 0 ;;
  *"-X DELETE"*)
    [ "$FAKE_DELETE_FAIL" = true ] && { echo "gh: Forbidden" >&2; exit 1; }
    exit 0 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

PR=https://github.com/o/r/pull/7
ONE_CHILD="$(printf '5\tfeat/x\n6\tmain\n')"
NO_CHILD=""

# check <name> <text the output must hold> <exit code> <url> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_HEAD_REPO=o/r FAKE_REF=feat/x FAKE_BASE=main FAKE_DEFAULT=main \
    FAKE_OPEN="$NO_CHILD" \
    FAKE_REF_STATE=present FAKE_PATCH_FAIL=false FAKE_DELETE_FAIL=false \
    "$@" bash scripts/delete-merged-branch.sh "$url" 2>&1)
  code=$?
  case $out in
    *"$want"*) hit=yes ;;
    *) hit=no ;;
  esac
  if [ "$hit" = yes ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got exit $code: $out"
    fail=1
  fi
}

# no_write <name>: the last call made no PATCH and no DELETE.
no_write() {
  if grep -q -- '-X' "$tmp/log"; then
    echo "FAIL $1: a write call was made"; fail=1
  else
    echo "ok   $1"
  fi
}

check "no URL prints usage and exits 2" 'usage: delete-merged-branch.sh' 2 ""
check "a non-PR URL prints usage and exits 2" 'usage: delete-merged-branch.sh' 2 \
  "https://example.com/x"
check "owner/repo#N is accepted" 'skipped: not merged' 0 "o/r#7" \
  FAKE_MERGED=false
check "a bad owner/repo#N prints usage and exits 2" \
  'usage: delete-merged-branch.sh' 2 "o/r#x"
check "a PR that is not merged is skipped" 'skipped: not merged' 0 "$PR" \
  FAKE_MERGED=false
no_write "a PR that is not merged makes no write"
check "an API error on the merged read fails" 'failed:' 1 "$PR" FAKE_MERGED=error
check "a fork head is skipped" 'skipped: fork branch' 0 "$PR" FAKE_HEAD_REPO=x/y
no_write "a fork head makes no write"
check "a null head repo is skipped as a fork" 'skipped: fork branch' 0 "$PR" \
  FAKE_HEAD_REPO=
check "the default branch is skipped" 'skipped: default branch' 0 "$PR" FAKE_REF=main
no_write "the default branch makes no write"
check "a branch already gone is reported" 'deleted: already gone' 0 "$PR" \
  FAKE_REF_STATE=gone
no_write "a branch already gone makes no write"
check "a non-404 read of the branch fails" 'failed: read feat/x' 1 "$PR" \
  FAKE_REF_STATE=error

check "an open child is retargeted, then the branch is deleted" \
  'retargeted: #5 to main' 0 "$PR" FAKE_OPEN="$ONE_CHILD"
check "the branch is deleted after its retarget" 'deleted: feat/x' 0 "$PR" \
  FAKE_OPEN="$ONE_CHILD"
if grep -q -- '-X PATCH repos/o/r/pulls/5 -f base=main' "$tmp/log" &&
  ! grep -q -- 'pulls/6' "$tmp/log" &&
  grep -q -- '-X DELETE repos/o/r/git/refs/heads/feat/x' "$tmp/log"; then
  echo "ok   only the child on the branch is retargeted, then the ref is deleted"
else
  echo "FAIL retarget or delete calls differ from the expected ones"; fail=1
fi

# A stacked child: the merged PR was based on feat/parent, not on main.
check "a stacked child is retargeted to the merged PR's base" \
  'retargeted: #5 to feat/parent' 0 "$PR" FAKE_OPEN="$ONE_CHILD" \
  FAKE_BASE=feat/parent
if grep -q -- '-X PATCH repos/o/r/pulls/5 -f base=feat/parent' "$tmp/log" &&
  ! grep -q -- 'base=main' "$tmp/log" && ! grep -q -- 'pulls/6' "$tmp/log"; then
  echo "ok   the stacked child is pointed at feat/parent, not main"
else
  echo "FAIL the stacked child was not retargeted to feat/parent alone"; fail=1
fi
check "a stacked branch is deleted after its retarget" 'deleted: feat/x' 0 "$PR" \
  FAKE_OPEN="$ONE_CHILD" FAKE_BASE=feat/parent
patch_line=$(grep -n -- '-X PATCH' "$tmp/log" | cut -d: -f1)
del_line=$(grep -n -- '-X DELETE' "$tmp/log" | cut -d: -f1)
if [ -n "$patch_line" ] && [ -n "$del_line" ] && [ "$patch_line" -lt "$del_line" ]; then
  echo "ok   the stacked retarget comes before the delete"
else
  echo "FAIL the stacked branch was not deleted after its retarget"; fail=1
fi

check "no open child: the branch is deleted alone" 'deleted: feat/x' 0 "$PR"

check "a failed retarget fails and does not delete" 'failed: retarget #5' 1 "$PR" \
  FAKE_OPEN="$ONE_CHILD" FAKE_PATCH_FAIL=true
if grep -q -- '-X DELETE' "$tmp/log"; then
  echo "FAIL a failed retarget still deleted the branch"; fail=1
else
  echo "ok   a failed retarget never deletes the branch"
fi
check "a failed delete fails" 'failed: delete feat/x' 1 "$PR" FAKE_DELETE_FAIL=true
exit $fail
