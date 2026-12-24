#!/bin/sh
# Offline checks of the bump commit in scripts/bump-at-merge.sh: the README pin
# moves in the same commit, on the checked head, and a README without a pin
# leaves the commit to package.json alone. A stub gh answers from FAKE_* variables
# and logs its calls; the bump tree and commit bodies are kept for the checks.
cd "$(dirname "$0")/.." || exit 1
unset CLAUDE_CODE_REMOTE
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
SHA=1111111111111111111111111111111111111111
BASE=2222222222222222222222222222222222222222
mkdir -p "$tmp/bin" "$tmp/pr/scripts"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "pr view "*) printf '{"state":"OPEN","baseRefName":"main","headRefName":"feat","headRefOid":"%s","isCrossRepository":false}\n' "$SHA" ;;
  "repo view "*) echo main ;;
  "api repos/o/r/contents/package.json?ref=$SHA") printf '{"sha":"blob1","content":"%s"}\n' "$(base64 <"$FAKE_HEAD_PKG" | tr -d '\n')" ;;
  "api repos/o/r/git/ref/heads/main --jq .object.sha") echo "$BASE" ;;
  "api repos/o/r/compare/$SHA...$BASE") echo '{"status":"behind","files":[]}' ;;
  "api repos/o/r/contents/package.json?ref=$BASE") printf '{"sha":"blob0","content":"%s"}\n' "$(printf '{"version": "0.70.53"}\n' | base64 | tr -d '\n')" ;;
  "api repos/o/r/readme?ref=$SHA") printf '{"path":"README.md","sha":"r1","content":"%s"}\n' "$(base64 <"$FAKE_README" | tr -d '\n')" ;;
  "api repos/o/r/git/commits/$SHA --jq .tree.sha") echo tree0 ;;
  "api -X POST repos/o/r/git/trees --input - --jq .sha") cat >"$LOG.tree"; echo tree1 ;;
  "api -X POST repos/o/r/git/commits --input - --jq .sha") cat >"$LOG.commit"; echo commit1 ;;
  "api -X PATCH repos/o/r/git/refs/heads/feat "*) echo '{}' ;;
  "api repos/o/r/commits/commit1 --jq .parents[].sha") echo "$SHA" ;;
  "api repos/o/r/contents/.changeset?ref=$SHA") echo "HTTP 404: Not Found" >&2; exit 1 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
cat >"$tmp/pr/scripts/has-ci.sh" <<'STUB'
echo "${FAKE_CI:-false}"
STUB
# A sed that refuses -i, as BSD sed on macOS fails the GNU form: the edit must
# not need it, so this check fails on Linux too when sed -i comes back.
real_sed=$(command -v sed)
cat >"$tmp/bin/sed" <<STUB
#!/bin/sh
case "\$1" in -i*) echo "sed -i is not portable" >&2; exit 1 ;; esac
exec "$real_sed" "\$@"
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/sed"
printf '{\n  "version": "0.70.53"\n}\n' >"$tmp/pkg.json"
printf '# r\n\nInstall: rein install -g "pr-handling@git+https://github.com/o/r.git#v0.70.53"\n' >"$tmp/pin.md"
printf '# r\n\nNo install line here.\n' >"$tmp/nopin.md"
run() { # <readme file> [head package.json] ; prints the bump answer, the log is in $tmp/log
  : >"$tmp/log"; rm -f "$tmp/log.tree" "$tmp/log.commit"
  env PATH="$tmp/bin:$PATH" LOG="$tmp/log" SHA="$SHA" BASE="$BASE" FAKE_HEAD_PKG="${2:-$tmp/pkg.json}" FAKE_README="$1" FAKE_CI="${FAKE_CI:-false}" \
    REIN_PR_HANDLING_DIR="$tmp/pr" sh -c 'bash scripts/bump-at-merge.sh https://github.com/o/r/pull/7 "$SHA"' 2>/dev/null
}
out=$(run "$tmp/pin.md")
case "$out" in *'"result":"bumped"'*'"sha":"commit1"'*) echo "ok   the bump commit is made on the head";; *) echo "FAIL the bump commit: $out"; fail=1;; esac
if grep -q '"path": "README.md"' "$tmp/log.tree" && grep -q 'v0.70.54' "$tmp/log.tree" && grep -q '"path": "package.json"' "$tmp/log.tree"; then
  echo "ok   the README pin moves in the same tree as package.json"
else
  echo "FAIL the README pin moves in the same tree: $(cat "$tmp/log.tree" 2>/dev/null | head -c 300)"; fail=1
fi
if grep -q 'git/refs/heads/feat' "$tmp/log" && grep -q 'force=false' "$tmp/log"; then echo "ok   the branch moves forward without force"; else echo "FAIL the branch moves forward without force"; fail=1; fi
out=$(run "$tmp/nopin.md")
case "$out" in *'"result":"bumped"'*) ;; *) echo "FAIL a README with no pin still bumps: $out"; fail=1 ;; esac
if grep -q '"path": "README.md"' "$tmp/log.tree"; then echo "FAIL a README with no pin is not in the tree"; fail=1; else echo "ok   a README with no pin is left out of the tree"; fi
# A repo with CI gets the bump commit too, and answers bumped_wait.
out=$(FAKE_CI=true run "$tmp/nopin.md")
case "$out" in *'"result":"bumped_wait"'*'"sha":"commit1"'*) echo "ok   a repo with CI answers bumped_wait with the bump commit";; *) echo "FAIL a repo with CI answers bumped_wait: $out"; fail=1;; esac
# A version not on a line of its own stays blocked, with or without CI, before any write call.
printf '{"name": "r", "version": "0.70.53"}\n' >"$tmp/oneline.json"
out=$(FAKE_CI=true run "$tmp/nopin.md" "$tmp/oneline.json")
case "$out" in *'"result":"blocked"'*'no version line'*) echo "ok   a repo with CI and no version line stays blocked";; *) echo "FAIL a repo with CI and no version line: $out"; fail=1;; esac
if grep -qE 'git/(trees|commits|refs)' "$tmp/log"; then echo "FAIL a repo with CI and no version line makes a write call"; fail=1; else echo "ok   a repo with CI and no version line makes no write call"; fi
# Without CI, a version not on a line of its own stays blocked (Jev, #200).
out=$(run "$tmp/nopin.md" "$tmp/oneline.json")
case "$out" in *'"result":"blocked"'*'no version line'*) echo "ok   no CI and no version line stays blocked";; *) echo "FAIL no CI and no version line: $out"; fail=1;; esac
# A head with no version key at all answers none and writes nothing.
printf '{\n  "name": "r"\n}\n' >"$tmp/nokey.json"
out=$(run "$tmp/nopin.md" "$tmp/nokey.json")
case "$out" in *'"result":"none"'*) echo "ok   a head with no version key answers none";; *) echo "FAIL a head with no version key: $out"; fail=1;; esac
if grep -qE 'git/(trees|commits|refs)' "$tmp/log"; then echo "FAIL a head with no version key makes a write call"; fail=1; fi
exit $fail
