#!/bin/sh
# Offline checks of scripts/remove-merged-worktree.sh: a temp clone with two
# worktrees and a stub gh. Only the merged branch's worktree goes.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$FAKE_PR"
STUB
chmod +x "$tmp/bin/gh"
c="$tmp/clone"
git init -q -b main "$c"
git -C "$c" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$c" worktree add -q -b feat/merged "$tmp/wt-merged"
git -C "$c" worktree add -q -b feat/live "$tmp/wt-live"
run() {
  env PATH="$tmp/bin:$PATH" FAKE_PR="$1" \
    bash scripts/remove-merged-worktree.sh o/r#7 "$c" 2>&1
}
is() {
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: want '$3', got '$2'"; fail=1; fi
}
out=$(run "OPEN false feat/merged")
is "an open PR removes nothing" "$out" "none"
touch "$tmp/wt-merged/dirt"
out=$(run "MERGED false feat/merged")
is "a dirty merged worktree stays" "$out" "dirty $tmp/wt-merged"
rm "$tmp/wt-merged/dirt"
(cd "$tmp/wt-merged" && exec sleep 30) &
live=$!
out=$(run "MERGED false feat/merged")
kill $live 2>/dev/null; wait $live 2>/dev/null
is "a worktree a running process works in stays" "$out" "in use $tmp/wt-merged"
out=$(run "MERGED false feat/merged")
is "the clean merged worktree is removed" "$out" "removed $tmp/wt-merged"
if [ -d "$tmp/wt-live" ]; then echo "ok   the other clean worktree stays"
else echo "FAIL the other worktree was removed"; fail=1; fi
out=$(run "MERGED false main")
is "the main checkout is never removed" "$out" "none"
if [ -d "$c/.git" ]; then echo "ok   the main checkout stays"
else echo "FAIL the main checkout was removed"; fail=1; fi
out=$(run "MERGED false feat/gone")
is "no worktree on the branch removes nothing" "$out" "none"
out=$(run "MERGED true feat/live")
is "a fork head with the same branch name removes nothing" "$out" "none"
printf 'build/\n' >"$tmp/wt-live/.gitignore"
git -C "$tmp/wt-live" add .gitignore
git -C "$tmp/wt-live" -c user.email=t@t -c user.name=t commit -q -m ignore
mkdir "$tmp/wt-live/build" && touch "$tmp/wt-live/build/out"
touch "$tmp/wt-live/loose"
out=$(run "MERGED false feat/live")
is "an untracked file makes the worktree dirty" "$out" "dirty $tmp/wt-live"
rm "$tmp/wt-live/loose"
out=$(run "MERGED false feat/live")
is "ignored build output does not make it dirty" "$out" "removed $tmp/wt-live"
if [ -d "$tmp/wt-live" ]; then echo "FAIL the ignored-output worktree was kept"; fail=1
else echo "ok   the worktree with ignored output is removed"; fi
git -C "$c" worktree add -q -b feat/locked "$tmp/wt-locked"
git -C "$c" worktree lock "$tmp/wt-locked"
out=$(run "MERGED false feat/locked")
code=$?
is "a refused worktree remove exits 1" "$code" "1"
if [ -d "$tmp/wt-locked" ]; then echo "ok   a refused remove leaves the worktree"
else echo "FAIL a refused remove deleted the worktree"; fail=1; fi
out=$(bash scripts/remove-merged-worktree.sh bad 2>&1)
code=$?
is "a bad ref exits 2" "$code" "2"
out=$(env PATH="$tmp/bin:$PATH" FAKE_PR="MERGED false x" \
  bash scripts/remove-merged-worktree.sh o/r#7 "$tmp/none" 2>&1)
is "a missing clone removes nothing" "$out" "no clone $tmp/none"
exit $fail
