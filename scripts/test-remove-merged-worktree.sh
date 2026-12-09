#!/bin/sh
# Offline checks of scripts/remove-merged-worktree.sh: a temp clone with two
# worktrees and a stub gh. Only the merged branch's worktree goes.
cd "$(dirname "$0")/.." || exit 1
fail=0
# pwd -P: on macOS the temp dir is a /var link to /private/var, and git names the real path.
tmp=$(cd "$(mktemp -d)" && pwd -P) || exit 1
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
printf 'build/\ntarget/\nnode_modules/\n' >"$tmp/wt-live/.gitignore"
git -C "$tmp/wt-live" add .gitignore
git -C "$tmp/wt-live" -c user.email=t@t -c user.name=t commit -q -m ignore
mkdir "$tmp/wt-live/build" && touch "$tmp/wt-live/build/out"
mkdir -p "$tmp/wt-live/target/debug" && touch "$tmp/wt-live/target/debug/app"
mkdir -p "$tmp/wt-live/node_modules/pkg" && touch "$tmp/wt-live/node_modules/pkg/i.js"
touch "$tmp/wt-live/loose"
out=$(run "MERGED false feat/live")
is "an untracked file makes the worktree dirty" "$out" "dirty $tmp/wt-live"
rm "$tmp/wt-live/loose"
out=$(run "MERGED false feat/live")
is "ignored build output does not make it dirty" "$out" "removed $tmp/wt-live"
if [ -d "$tmp/wt-live" ]; then echo "FAIL the ignored-output worktree was kept"; fail=1
else echo "ok   the worktree with ignored build output is removed"; fi
git -C "$c" worktree add -q -b feat/env "$tmp/wt-env"
printf 'build/\n.env\n*.local\n' >"$tmp/wt-env/.gitignore"
git -C "$tmp/wt-env" add .gitignore
git -C "$tmp/wt-env" -c user.email=t@t -c user.name=t commit -q -m ignore
mkdir "$tmp/wt-env/build" && touch "$tmp/wt-env/build/out"
touch "$tmp/wt-env/.env" "$tmp/wt-env/app.local"
out=$(run "MERGED false feat/env")
is "ignored .env and .local files keep the worktree and are named" "$out" "kept $tmp/wt-env: .env, app.local"
if [ -f "$tmp/wt-env/.env" ] && [ -f "$tmp/wt-env/app.local" ]; then echo "ok   the ignored files are still there"
else echo "FAIL an ignored file was deleted"; fail=1; fi
rm "$tmp/wt-env/.env" "$tmp/wt-env/app.local"
out=$(run "MERGED false feat/env")
is "only build output left: the worktree is removed" "$out" "removed $tmp/wt-env"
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
git -C "$tmp" init -q -b main sub-src
git -C "$tmp/sub-src" -c user.email=t@t -c user.name=t commit -q --allow-empty -m s
git -C "$c" worktree add -q -b feat/sub "$tmp/wt-sub"
git -C "$tmp/wt-sub" -c protocol.file.allow=always -c user.email=t@t -c user.name=t \
  submodule add -q "$tmp/sub-src" lib >/dev/null 2>&1
git -C "$tmp/wt-sub" -c user.email=t@t -c user.name=t commit -q -m sub
out=$(run "MERGED false feat/sub")
is "a clean worktree with a submodule is kept, with a message" "$out" "kept $tmp/wt-sub: submodule"
if [ -d "$tmp/wt-sub" ]; then echo "ok   the submodule worktree stays"
else echo "FAIL the submodule worktree was removed"; fail=1; fi
exit $fail
