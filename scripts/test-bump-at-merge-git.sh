#!/usr/bin/env bash
# The cloud path of bump-at-merge.sh, offline: a bare repo stands in for GitHub
# (git url rewrite) and a gh stub answers the reads from it.
set -uo pipefail
# One run code for every FAIL line here and for the blocked reasons of the script.
export CLAUDE_CODE_SESSION_ID="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
die() { echo "FAIL $1 (run $CLAUDE_CODE_SESSION_ID)"; exit 1; }
cd "$(dirname "$0")/.." || die "cannot enter the repo root"
root="$PWD"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
mkdir -p "$tmp/bin" "$tmp/pr/scripts"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$tmp/remote.git.insteadOf" GIT_CONFIG_VALUE_0="https://github.com/o/r.git"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
g() { git -C "$R" "$@"; }
args="$*"
case "$args" in
  "pr view "*) jq -cn --arg h "$SHA" '{state: "OPEN", baseRefName: "main", headRefName: "feat", headRefOid: $h, isCrossRepository: false}' ;;
  "repo view "*) echo main ;;
  "api repos/o/r/git/ref/heads/main "*) g rev-parse main ;;
  "api repos/o/r/contents/package.json?ref="*) printf '{"content":"%s"}\n' "$(g show "${args##*ref=}:package.json" | base64 -w0)" ;;
  "api repos/o/r/readme?ref="*) printf '{"path":"README.md","content":"%s"}\n' "$(g show "${args##*ref=}:README.md" | base64 -w0)" ;;
  "api repos/o/r/contents/.changeset?ref="*) g cat-file -e "${args##*ref=}:.changeset" 2>/dev/null && echo '[]' || { echo "HTTP 404: Not Found" >&2; exit 1; } ;;
  "api repos/o/r/compare/"*) printf '{"status":"%s","files":[{"filename":"package.json"}]}\n' "$STATUS" ;;
  "api repos/o/r/commits/"*) c="${2##*/}"; g rev-list --parents -n1 "$c" | tr ' ' '\n' | tail -n +2 ;;
  *) echo "unexpected call: $args" >&2; exit 1 ;;
esac
STUB
echo 'echo false' >"$tmp/pr/scripts/has-ci.sh"
chmod +x "$tmp/bin/gh"

pkg() { printf '{\n  "version": "%s"\n}\n' "$1" >package.json; }
setup() { # <head file to change> ; main moves to 1.0.3 after the branch point
  rm -rf "$tmp/remote.git" "$tmp/work"
  git init -q -b main "$tmp/work" && cd "$tmp/work" || die "cannot enter the fixture repo"
  pkg 1.0.0; printf 'rein install -g github:o/r#v1.0.0\n' >README.md; echo a >a.txt
  git add . && git commit -qm base
  git checkout -qb feat; echo head >"$1"; git add . && git commit -qm head
  git checkout -q main; pkg 1.0.3; echo base >a.txt; git commit -qam moved
  git clone -q --bare . "$tmp/remote.git"
  SHA="$(git rev-parse feat)" BASE="$(git rev-parse main)"
  cd "$root" || die "cannot return to the repo root"
}
run() { # [env options]
  env "$@" PATH="$tmp/bin:$PATH" R="$tmp/remote.git" SHA="$SHA" STATUS=diverged CLAUDE_CODE_REMOTE=true \
    REIN_PR_HANDLING_DIR="$tmp/pr" bash scripts/bump-at-merge.sh https://github.com/o/r/pull/7 "$SHA"
}
check() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want '$2' got '$3' (run $CLAUDE_CODE_SESSION_ID)"; fail=1; fi; }
has() { # <name> <reason> <text>...
  local name="$1" reason="$2" text
  shift 2
  for text; do
    [[ "$reason" == *"$text"* ]] || check "$name" "$text" "$reason"
  done
}
reason() { jq -r .reason <<<"$out"; }
remote() { git -C "$tmp/remote.git" "$@"; }

setup b.txt
out="$(run)"
check "the bump is made" bumped "$(jq -r .result <<<"$out")"
new="$(remote rev-parse feat)"
check "the pushed head is the answered sha" "$new" "$(jq -r .sha <<<"$out")"
check "the parents are the head then the base" "$SHA $BASE" "$(remote log -1 --format=%P feat)"
check "the version is the base patch plus one" 1.0.4 "$(remote show feat:package.json | jq -r .version)"
check "the README pin moves" "rein install -g github:o/r#v1.0.4" "$(remote show feat:README.md)"
check "both sides of the merge are kept" "base head" "$(remote show feat:a.txt) $(remote show feat:b.txt)"

# A repo with a .changeset/ directory: the bump commit adds an empty changeset.
setup b.txt
git -C "$tmp/work" checkout -q feat && mkdir -p "$tmp/work/.changeset" && echo '{}' >"$tmp/work/.changeset/config.json" &&
  git -C "$tmp/work" add -A && git -C "$tmp/work" commit -qm changesets && git -C "$tmp/work" push -q "$tmp/remote.git" feat &&
  SHA="$(git -C "$tmp/work" rev-parse feat)"
out="$(run)"
check "a changeset directory: the bump is made" bumped "$(jq -r .result <<<"$out")"
check "a changeset directory: the bump commit adds an empty changeset" $'---\n---' "$(remote show feat:.changeset/bump-1-0-4.md)"

setup a.txt
out="$(run)"
check "a conflict is blocked" blocked "$(jq -r .result <<<"$out")"
check "a conflict leaves the head" "$SHA" "$(remote rev-parse feat)"
has "a conflict says why" "$(reason)" "git could not merge the base into the branch, so nothing was merged" \
  "git said: CONFLICT" "(run $CLAUDE_CODE_SESSION_ID)"
out="$(run -u CLAUDE_CODE_SESSION_ID)"
[[ "$(reason)" =~ \(run\ [0-9]+-[0-9]+\)$ ]]
check "with no session id the run code is time-pid" 0 "$?"

setup b.txt
printf '#!/bin/sh\necho policy says no\nexit 1\n' >"$tmp/remote.git/hooks/pre-receive"
chmod +x "$tmp/remote.git/hooks/pre-receive"
out="$(run)"
check "a refused push is blocked" blocked "$(jq -r .result <<<"$out")"
has "a refused push says why" "$(reason)" "the branch did not take the bump commit, so nothing was merged" \
  "then run the merge again" "[remote rejected]" "pre-receive hook declined" "remote: policy says no" \
  "(run $CLAUDE_CODE_SESSION_ID)"
# The head moves after the last PR read: the stub moves it as git pushes.
for move in delete rewind; do
  setup b.txt
  before="$(remote rev-parse feat~1)"
  if [[ "$move" == delete ]]; then act="update-ref -d refs/heads/feat"; else act="update-ref refs/heads/feat $before"; fi
  cat >"$tmp/bin/git" <<EOF2
#!/usr/bin/env bash
[[ " \$* " != *" push "* ]] || $(command -v git) -C "$tmp/remote.git" $act
exec $(command -v git) "\$@"
EOF2
  chmod +x "$tmp/bin/git"
  out="$(run)"
  rm "$tmp/bin/git"
  check "a $move just before the push is blocked" blocked "$(jq -r .result <<<"$out")"
  has "a $move just before the push says why" "$(reason)" "! [rejected]" "(stale info)" "(run $CLAUDE_CODE_SESSION_ID)"
  now="$(remote rev-parse -q --verify refs/heads/feat || echo gone)"
  if [[ "$move" == delete ]]; then check "a deleted head stays deleted" gone "$now"; else check "a rewound head stays rewound" "$before" "$now"; fi
done
exit $fail
