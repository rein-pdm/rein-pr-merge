#!/bin/sh
# Offline checks of scripts/remove-merged-worktree.sh: a temp clone with two
# worktrees and a stub gh. Only the merged branch's worktree goes.
cd "$(dirname "$0")/.." || exit 1
fail=0
# pwd -P: on macOS the temp dir is a /var link to /private/var, and git names the real path.
tmp=$(cd "$(mktemp -d)" && pwd -P) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export WORKTREE_ROOT="$tmp/wts"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
# Only the PR URL of the test is answered: any other PR argument is an error.
case "$1 $2 $3 $4" in
  "pr view https://github.com/o/r/pull/7 --json") echo "$FAKE_PR" ;;
  *) echo "gh: unexpected call: $*" >&2; exit 1 ;;
esac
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
# Wait until the background process has entered the worktree (up to 5 s), so the check is not raced.
i=0
while [ "$i" -lt 50 ] && [ "$(readlink /proc/$live/cwd 2>/dev/null)" != "$tmp/wt-merged" ]; do
  sleep 0.1; i=$((i + 1))
done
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

# No clone argument: the default clone is searched, then the clones of linked worktrees.
mkdir -p "$tmp/code/o"
git init -q -b main "$tmp/code/o/r"
git -C "$tmp/code/o/r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$tmp/code/o/r" worktree add -q -b feat/default "$tmp/wt-default"
run_default() {
  env CODE_ROOT="$tmp/code" PATH="$tmp/bin:$PATH" FAKE_PR="$1" \
    bash scripts/remove-merged-worktree.sh o/r#7 2>&1
}
out=$(run_default "MERGED false feat/default")
is "no clone argument removes a worktree of the default clone" "$out" "removed $tmp/wt-default"
# A second clone of the repo owns a worktree under WORKTREE_ROOT.
second="$tmp/second"
git init -q -b main "$second"
git -C "$second" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$second" remote add origin git@github.com:o/r.git
mkdir -p "$tmp/wts/o__r"
git -C "$second" worktree add -q -b feat/second "$tmp/wts/o__r/wt-second"
out=$(run_default "MERGED false feat/second")
is "no clone argument removes a merged worktree of a second clone" "$out" "removed $tmp/wts/o__r/wt-second"
if [ -d "$tmp/wts/o__r/wt-second" ]; then echo "FAIL the second clone's worktree stayed"; fail=1
else echo "ok   the second clone's worktree is gone"; fi
if [ -d "$second/.git" ]; then echo "ok   the second clone stays"
else echo "FAIL the second clone was removed"; fail=1; fi
# A clone of another repo is never searched, even when its branch name matches.
other="$tmp/other"
git init -q -b main "$other"
git -C "$other" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$other" remote add origin git@github.com:p/q.git
mkdir -p "$tmp/wts/p__q"
git -C "$other" worktree add -q -b feat/other "$tmp/wts/p__q/wt-other"
out=$(run_default "MERGED false feat/other")
is "a clone of another repo is not searched" "$out" "none"
if [ -d "$tmp/wts/p__q/wt-other" ]; then echo "ok   the other repo's worktree stays"
else echo "FAIL the other repo's worktree was removed"; fail=1; fi
# A clone whose origin is another host with the same path is not searched.
mirror="$tmp/mirror"
git init -q -b main "$mirror"
git -C "$mirror" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$mirror" remote add origin https://example.org/mirror/o/r.git
mkdir -p "$tmp/wts/o__r"
git -C "$mirror" worktree add -q -b feat/mirror "$tmp/wts/o__r/wt-mirror"
out=$(run_default "MERGED false feat/mirror")
is "a clone on another host with the same path is not searched" "$out" "none"
if [ -d "$tmp/wts/o__r/wt-mirror" ]; then echo "ok   the mirror's worktree stays"
else echo "FAIL the mirror's worktree was removed"; fail=1; fi
# A bare mirror's worktree is not searched: its common dir is not a .git directory.
git init -q -b main "$tmp/bsrc"
git -C "$tmp/bsrc" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git clone -q --bare "$tmp/bsrc" "$tmp/bare.git"
git -C "$tmp/bare.git" remote set-url origin git@github.com:o/r.git
git -C "$tmp/bare.git" worktree add -q -b feat/bare "$tmp/wts/o__r/wt-bare" main
out=$(run_default "MERGED false feat/bare")
is "a bare mirror's worktree is not searched" "$out" "none"
if [ -d "$tmp/wts/o__r/wt-bare" ]; then echo "ok   the bare mirror's worktree stays"
else echo "FAIL the bare mirror's worktree was removed"; fail=1; fi
# An ignored build directory nested in a tracked directory is not build output.
git -C "$c" worktree add -q -b feat/nested "$tmp/wt-nested"
mkdir "$tmp/wt-nested/config" && touch "$tmp/wt-nested/config/keep.txt"
printf 'build\n' >"$tmp/wt-nested/.gitignore"
git -C "$tmp/wt-nested" add .gitignore config/keep.txt
git -C "$tmp/wt-nested" -c user.email=t@t -c user.name=t commit -q -m nested
mkdir "$tmp/wt-nested/config/build" && touch "$tmp/wt-nested/config/build/out"
out=$(run "MERGED false feat/nested")
is "a nested ignored build directory keeps the worktree and is named" "$out" "kept $tmp/wt-nested: config/build"
# GitHub names are case-insensitive: an origin with upper case is searched.
upper="$tmp/upper"
git init -q -b main "$upper"
git -C "$upper" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$upper" remote add origin git@github.com:O/R.git
git -C "$upper" worktree add -q -b feat/upper "$tmp/wts/o__r/wt-upper"
out=$(run_default "MERGED false feat/upper")
is "an origin in other case is searched" "$out" "removed $tmp/wts/o__r/wt-upper"
exit $fail
