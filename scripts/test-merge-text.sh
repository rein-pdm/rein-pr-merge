#!/bin/sh
# Walks each merge-gated.sh command in the merge step text (merge_once.rein)
# into scripts/merge-gated.sh. Each command must pass the argument check: no
# usage error (exit 2), and the call reaches gh. A stub gh logs its calls.
# A control with a stray word, as in the old text, must fail with the usage error.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
exit 1
STUB
chmod +x "$tmp/bin/gh"
pr=https://github.com/o/r/pull/7
sha=0123456789abcdef0123456789abcdef01234567
text=merge_commit/merge/merge_checked/merge_once.rein

# Each merge-gated.sh command in the text, from its first argument on.
tails=$(grep -o 'merge-gated\.sh"\{0,1\} "\${pr}" \${sha}[^`.]*' "$text" |
  sed 's/^merge-gated\.sh"\{0,1\} //')
if [ -z "$tails" ]; then
  echo "FAIL the merge text has no merge-gated.sh command"
  exit 1
fi
found=0
while IFS= read -r tail; do
  found=$((found + 1))
  eval "set -- $tail"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" bash scripts/merge-gated.sh "$@" 2>&1)
  rc=$?
  if [ "$rc" -eq 2 ] || printf '%s' "$out" | grep -q '^usage:'; then
    echo "FAIL the merge text command is a usage error: $tail: $out"
    fail=1
  else
    echo "ok   the merge text command reaches the script: $tail"
  fi
done <<EOF
$tails
EOF
if [ "$found" -lt 1 ]; then fail=1; fi
if [ -s "$tmp/log" ]; then echo "ok   gh was called"; else echo "FAIL gh was never called"; fail=1; fi

out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" bash scripts/merge-gated.sh "$pr" "$sha" once 2>&1)
rc=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q '^usage:'; then
  echo "ok   control: a stray word is a usage error"
else
  echo "FAIL control: a stray word should be a usage error, got exit $rc: $out"
  fail=1
fi

# The delete_branch text moves children to the merged PR's base branch, not the default branch.
dtext=merge_commit/merge/merge_checked/merge_once/delete_branch.rein
dflat=$(tr '\n' ' ' <"$dtext" | tr -s ' ')
if printf '%s' "$dflat" | grep -q 'at the base branch that the merged pull request merged into' &&
  ! printf '%s' "$dflat" | grep -q 'based on that branch at the default branch'; then
  echo "ok   delete_branch text names the merged PR base branch for children"
else
  echo "FAIL delete_branch text should name the merged PR base branch, not the default branch"
  fail=1
fi

# The delete_branch text prints the exact answer key, not the longer key ending in delete_branch.done.
if printf '%s' "$dflat" | grep -qF 'Answer key \`merge_commit/merge/merge_checked/merge_once.branch\`' &&
  ! printf '%s' "$dflat" | grep -q 'delete_branch\.done'; then
  echo "ok   delete_branch text prints the exact answer key"
else
  echo "FAIL delete_branch text should print the exact answer key merge_commit/merge/merge_checked/merge_once.branch"
  fail=1
fi
exit $fail
