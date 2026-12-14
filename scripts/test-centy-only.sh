#!/bin/sh
# Check centy-only.sh: a fideslayer/.centy pull request whose files are all
# Centy records prints centy-only; any other file, repo, or read failure prints
# normal. gh is stubbed, so no network is used.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
[ -n "$GH_FAIL" ] && exit 1
printf '%s\n' "$GH_FILES"
STUB
chmod +x "$tmp/bin/gh"
PATH="$tmp/bin:$PATH"
export PATH
URL=https://github.com/fideslayer/.centy/pull/1
RECORDS="epics/a.md
issues/b.md
docs/c.md
comments/d.md
user_stories/e.md
templates/f.md
archived/g.md
links/h.md
config.json
organization.json
.centy-manifest.json"

check() {
  want=$1
  files=$2
  shift 2
  got=$(GH_FILES="$files" bash scripts/centy-only.sh "$@" 2>/dev/null)
  if [ "$got" != "$want" ]; then
    echo "FAIL want $want, got $got for: $*"
    fail=1
  fi
}

check centy-only "$RECORDS" "$URL"
check centy-only "issues/b.md" fideslayer/.centy#1
check normal "$RECORDS
src/main.rs" "$URL"
check normal "README.md" "$URL"
check normal "cspell.json" "$URL"
check normal "" "$URL"
check normal "issues/b.md" https://github.com/fideslayer/other/pull/1
check normal "issues/b.md" tupe12334/rein-pr-merge#1

got=$(GH_FAIL=1 GH_FILES="issues/b.md" bash scripts/centy-only.sh "$URL" 2>/dev/null)
if [ "$got" != normal ]; then
  echo "FAIL a failed gh read prints normal: $got"
  fail=1
fi

out=$(GH_FILES="issues/b.md" bash scripts/centy-only.sh ../.centy#1 2>/dev/null)
rc=$?
if [ "$rc" != 2 ] || [ -n "$out" ]; then
  echo "FAIL a bad form exits 2 with no stdout: rc=$rc out=$out"
  fail=1
fi

if [ "$fail" = 0 ]; then echo "ok: centy-only tests passed"; fi
exit "$fail"
