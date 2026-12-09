#!/usr/bin/env bash
# Check pr-url.sh, the parser for PR references. A full URL and owner/repo#N
# give the URL. A bad ref prints nothing and exits 2.
cd "$(dirname "$0")/.." || exit 1
fail=0
URL=https://github.com/owner/repo/pull/7

# check <name> <want stdout> <want exit> <ref>
check() {
  name=$1 want=$2 want_code=$3 ref=$4
  out=$(bash scripts/pr-url.sh "$ref" 2>/dev/null)
  code=$?
  if [ "$out" = "$want" ] && [ "$code" = "$want_code" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want' exit $want_code, got '$out' exit $code"; fail=1
  fi
}

check "a full URL is kept" "$URL" 0 "$URL"
check "a URL with a trailing slash loses it" "$URL" 0 "$URL/"
check "owner/repo#N becomes the URL" "$URL" 0 owner/repo#7
check "a short ref with letters is a usage error" "" 2 owner/repo#x
check "a bare number is a usage error" "" 2 7
check "an issue URL is a usage error" "" 2 https://github.com/owner/repo/issues/7
check "an empty ref is a usage error" "" 2 ""
check "a parent-directory owner is a usage error" "" 2 ../repo#1
check "a repo that starts with a dot is kept" "https://github.com/owner/.github/pull/7" 0 owner/.github#7
check "a dot-named repo in a URL is kept" "https://github.com/owner/.github/pull/7" 0 https://github.com/owner/.github/pull/7
check "a repo named . is a usage error" "" 2 owner/.#7
check "a repo named .. in a URL is a usage error" "" 2 https://github.com/owner/../pull/7

# Each PR script must take its PR argument through pr-url.sh.
for s in release-note is-language-repo delete-merged-branch merge-gated post-merge-record trusted-author update-base-children promotion-target; do
  if grep -qF 'pr-url.sh' "scripts/$s.sh"; then
    echo "ok   $s.sh calls pr-url.sh"
  else
    echo "FAIL $s.sh does not call pr-url.sh"; fail=1
  fi
done
exit $fail
