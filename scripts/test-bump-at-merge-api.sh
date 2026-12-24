#!/usr/bin/env bash
# Offline checks of the base-first path of scripts/bump-at-merge.sh: when the base
# is ahead or diverged and changed package.json or the README, the base comes in
# before the bump. A stub gh answers by API path from FAKE_* files and logs its
# calls; the bodies of the merge, tree and commit calls are kept for the checks.
cd "$(dirname "$0")/.." || exit 1
unset CLAUDE_CODE_REMOTE
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
SHA=1111111111111111111111111111111111111111
BASE=2222222222222222222222222222222222222222
BASE2=3333333333333333333333333333333333333333
MERGED=4444444444444444444444444444444444444444
mkdir -p "$tmp/bin" "$tmp/pr/scripts"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "pr view "*)
    n=$(cat "$LOG.pr" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$LOG.pr"
    state="${FAKE_STATE:-OPEN}"; [ "$n" -ge 2 ] && state="${FAKE_LATE_STATE:-$state}"
    printf '{"state":"%s","baseRefName":"main","headRefName":"feat","headRefOid":"%s","isCrossRepository":false}\n' "$state" "$SHA" ;;
  "repo view "*) echo main ;;
  "api repos/o/r/git/ref/heads/main --jq .object.sha")
    n=$(cat "$LOG.refs" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$LOG.refs"
    if [ "$n" -gt 1 ] && [ -n "$FAKE_MOVE" ]; then echo "$BASE2"; else echo "$BASE"; fi ;;
  "api repos/o/r/compare/$SHA...$BASE") cat "$FAKE_CMP" ;;
  "api repos/o/r/contents/package.json?ref=$SHA") printf '{"sha":"b1","content":"%s"}\n' "$(base64 <"$FAKE_HEAD_PKG" | tr -d '\n')" ;;
  "api repos/o/r/contents/package.json?ref=$BASE") printf '{"sha":"b2","content":"%s"}\n' "$(base64 <"$FAKE_BASE_PKG" | tr -d '\n')" ;;
  "api repos/o/r/contents/package.json?ref=$MERGED") printf '{"sha":"b3","content":"%s"}\n' "$(base64 <"$FAKE_BASE_PKG" | tr -d '\n')" ;;
  "api repos/o/r/readme?ref="*) printf '{"path":"README.md","sha":"r1","content":"%s"}\n' "$(printf '# r\n' | base64 | tr -d '\n')" ;;
  "api repos/o/r/git/commits/$SHA --jq .tree.sha") echo treeH ;;
  "api repos/o/r/git/commits/$BASE --jq .tree.sha") echo treeB ;;
  "api repos/o/r/git/commits/$MERGED --jq .tree.sha") echo treeM ;;
  "api -X POST repos/o/r/merges --input - --jq .sha")
    cat >"$LOG.merge"
    if [ "$FAKE_MERGE" = conflict ]; then echo "HTTP 409: Merge conflict" >&2; exit 1; fi
    echo "$MERGED" ;;
  "api -X POST repos/o/r/git/refs "*) echo '{}' ;;
  "api -X DELETE repos/o/r/git/refs/heads/bump-tmp/7") echo '{}' ;;
  "api -X POST repos/o/r/git/trees --input - --jq .sha") cat >"$LOG.tree"; echo tree1 ;;
  "api -X POST repos/o/r/git/commits --input - --jq .sha") cat >"$LOG.commit"; echo commit1 ;;
  "api -X PATCH repos/o/r/git/refs/heads/feat "*) echo '{}' ;;
  "api repos/o/r/commits/commit1 --jq .parents[].sha") jq -r '.parents[]' "$LOG.commit" ;;
  "api repos/o/r/contents/.changeset?ref="*)
    case "$FAKE_CHANGESET" in
      yes) echo '[{"name":"README.md"}]' ;;
      error) echo "HTTP 500: boom" >&2; exit 1 ;;
      *) echo "HTTP 404: Not Found" >&2; exit 1 ;;
    esac ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
cat >"$tmp/pr/scripts/has-ci.sh" <<'STUB'
echo "${FAKE_CI:-false}"
STUB
chmod +x "$tmp/bin/gh" "$tmp/pr/scripts/has-ci.sh"
printf '{\n  "version": "0.70.50"\n}\n' >"$tmp/head.json"
printf '{\n  "version": "0.70.53"\n}\n' >"$tmp/base.json"
printf '{"status":"ahead","files":[{"filename":"package.json"}]}\n' >"$tmp/ahead.json"
printf '{"status":"diverged","files":[{"filename":"package.json"}]}\n' >"$tmp/diverged.json"
printf '{"status":"behind","files":[{"filename":"src/a.js"}]}\n' >"$tmp/behind.json"
jq -cn '{status: "ahead", files: [range(300) | {filename: ("src/f" + tostring + ".js")}]}' >"$tmp/capped.json"

run() { # <compare file> ; prints the bump answer, the calls are in $tmp/log
  : >"$tmp/log"; rm -f "$tmp/log."*
  env PATH="$tmp/bin:$PATH" LOG="$tmp/log" SHA="$SHA" BASE="$BASE" BASE2="$BASE2" MERGED="$MERGED" \
    FAKE_STATE="${FAKE_STATE:-OPEN}" FAKE_LATE_STATE="${FAKE_LATE_STATE:-}" \
    FAKE_CMP="$1" FAKE_HEAD_PKG="$tmp/head.json" FAKE_BASE_PKG="$tmp/base.json" FAKE_CHANGESET="${FAKE_CHANGESET:-no}" \
    FAKE_MERGE="${FAKE_MERGE:-ok}" FAKE_MOVE="${FAKE_MOVE:-}" FAKE_CI="${FAKE_CI:-false}" REIN_PR_HANDLING_DIR="$tmp/pr" \
    bash scripts/bump-at-merge.sh https://github.com/o/r/pull/7 "$SHA" 2>/dev/null
}
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1: $2"; fail=1; }
patches() { grep -c 'api -X PATCH' "$tmp/log"; }
merges() { grep -c 'merges' "$tmp/log"; }
parents_are() { # <parent sha...> ; the bump commit has exactly these parents, in order
  want=$(printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(length > 0))')
  jq -e --argjson w "$want" '.parents == $w' "$tmp/log.commit" >/dev/null 2>&1
}
last_is_delete() { tail -n1 "$tmp/log" | grep -q 'DELETE .*bump-tmp/7'; }

# a. ahead, the base changed package.json: the base tip is the bump base.
out=$(run "$tmp/ahead.json")
case "$out" in *'"result":"bumped"'*) ;; *) bad "a ahead: the bump is made" "$out"; out="" ;; esac
if [ -n "$out" ]; then
  if [ "$(patches)" = 1 ] && [ "$(merges)" = 0 ] && parents_are "$SHA" "$BASE"; then
    ok "a ahead, base touched package.json: one head PATCH, parents head and base, no merge"
  else
    bad "a ahead" "patches=$(patches) merges=$(merges) log=$(cat "$tmp/log")"
  fi
fi

# b. diverged, the merge of the base succeeds: the merge runs in the temp ref.
out=$(run "$tmp/diverged.json")
case "$out" in *'"result":"bumped"'*) ;; *) bad "b diverged: the bump is made" "$out" ;; esac
if [ "$(patches)" = 1 ] && grep -q '"base": "bump-tmp/7"' "$tmp/log.merge" && grep -q "\"head\": \"$BASE\"" "$tmp/log.merge" &&
  parents_are "$SHA" "$BASE" && last_is_delete; then
  ok "b diverged, merge 201: merge base is the temp ref, one head PATCH, parents head and base, temp ref deleted"
else
  bad "b diverged merge 201" "patches=$(patches) merge=$(cat "$tmp/log.merge" 2>/dev/null) log=$(cat "$tmp/log")"
fi

# c. diverged, the merge conflicts: blocked, the head stays, the temp ref goes.
out=$(FAKE_MERGE=conflict run "$tmp/diverged.json")
if grep -q '"result":"blocked"' <<<"$out" && [ "$(patches)" = 0 ] && last_is_delete && ! grep -q 'git/trees' "$tmp/log"; then
  ok "c diverged, merge 409: blocked, no head PATCH, temp ref deleted"
else
  bad "c diverged merge 409" "$out log=$(cat "$tmp/log")"
fi

# d. behind, the base did not change package.json or the README: today's bump.
out=$(run "$tmp/behind.json")
case "$out" in *'"result":"bumped"'*) ;; *) bad "d behind: the bump is made" "$out" ;; esac
if [ "$(merges)" = 0 ] && [ "$(patches)" = 1 ] && parents_are "$SHA"; then
  ok "d behind, base untouched: today's single-parent bump, no merge"
else
  bad "d behind" "merges=$(merges) patches=$(patches) log=$(cat "$tmp/log")"
fi

# e. the base tip moves before the head moves: blocked, no head PATCH.
out=$(FAKE_MOVE=1 run "$tmp/ahead.json")
if grep -q '"result":"blocked"' <<<"$out" && grep -q 'base moved' <<<"$out" && [ "$(patches)" = 0 ]; then
  ok "e base moved before the PATCH: blocked, no head PATCH"
else
  bad "e base moved" "$out patches=$(patches)"
fi

# f. the repo has CI: bumped_wait, the bump commit goes on the head, no merge.
out=$(FAKE_CI=true run "$tmp/ahead.json")
if grep -q '"result":"bumped_wait"' <<<"$out" && [ "$(patches)" = 1 ] && [ "$(merges)" = 0 ] && parents_are "$SHA" "$BASE"; then
  ok "f has-ci true: bumped_wait, base first, one head PATCH, no merge"
else
  bad "f has-ci true" "$out patches=$(patches) merges=$(merges) log=$(cat "$tmp/log")"
fi

# g. the compare list is capped at 300 files: it counts as touched.
out=$(run "$tmp/capped.json")
case "$out" in *'"result":"bumped"'*) ;; *) bad "g capped: the bump is made" "$out" ;; esac
if [ "$(patches)" = 1 ] && [ "$(merges)" = 0 ] && parents_are "$SHA" "$BASE"; then
  ok "g capped files list: treated as touched, base first"
else
  bad "g capped files list" "patches=$(patches) merges=$(merges) log=$(cat "$tmp/log")"
fi

# h. the PR is merged up front: blocked, no head PATCH.
out=$(FAKE_STATE=MERGED run "$tmp/ahead.json")
if grep -q '"result":"blocked"' <<<"$out" && [ "$(patches)" = 0 ]; then
  ok "h PR merged up front: blocked, no head PATCH"
else
  bad "h PR merged up front" "$out patches=$(patches)"
fi

# i. the PR is merged by the second read, just before the PATCH: blocked, no head PATCH.
out=$(FAKE_LATE_STATE=MERGED run "$tmp/ahead.json")
if grep -q '"result":"blocked"' <<<"$out" && grep -q 'the PR is merged' <<<"$out" && [ "$(patches)" = 0 ] && [ "$(cat "$tmp/log.pr")" = 2 ]; then
  ok "i PR merged before the PATCH: blocked, no head PATCH"
else
  bad "i PR merged before the PATCH" "$out patches=$(patches) pr_reads=$(cat "$tmp/log.pr" 2>/dev/null)"
fi

# j. the repo has a .changeset/ directory: the bump commit adds the empty changeset next to package.json.
out=$(FAKE_CHANGESET=yes run "$tmp/behind.json")
if grep -q '"result":"bumped"' <<<"$out" && [ "$(patches)" = 1 ] &&
  jq -e '.tree[] | select(.path == ".changeset/bump-0-70-54.md" and .content == "---\n---\n")' "$tmp/log.tree" >/dev/null &&
  jq -e '.tree[] | select(.path == "package.json")' "$tmp/log.tree" >/dev/null; then
  ok "j .changeset present: the bump commit adds an empty changeset with package.json"
else
  bad "j .changeset present" "$out tree=$(cat "$tmp/log.tree" 2>/dev/null)"
fi

# k. no .changeset/ directory: the bump commit holds package.json only.
out=$(run "$tmp/behind.json")
if grep -q '"result":"bumped"' <<<"$out" && ! grep -q changeset "$tmp/log.tree"; then
  ok "k no .changeset directory: no changeset in the bump commit"
else
  bad "k no .changeset directory" "$out tree=$(cat "$tmp/log.tree" 2>/dev/null)"
fi

# l. the .changeset directory cannot be read (not a 404): blocked, no tree or PATCH.
out=$(FAKE_CHANGESET=error run "$tmp/behind.json")
if grep -q '"result":"blocked"' <<<"$out" && [ "$(patches)" = 0 ] && ! grep -q 'git/trees' "$tmp/log"; then
  ok "l .changeset read fails: blocked, no tree, no head PATCH"
else
  bad "l .changeset read fails" "$out log=$(cat "$tmp/log")"
fi
exit $fail
