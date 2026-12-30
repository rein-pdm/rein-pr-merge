#!/bin/sh
# Offline checks of scripts/release-rein-program.sh. A stub gh, a stub rein and
# a stub cargo on PATH answer from FAKE_* variables and log each call, so no
# GitHub call is made and no program is installed.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  *"/issues/"*"/comments "*)
    # FAKE_COMMENTS_JSON runs the script's own jq filter, so its author check is real.
    if [ -n "$FAKE_COMMENTS_JSON" ]; then
      for f; do :; done
      printf '%s' "$FAKE_COMMENTS_JSON" | jq -r "$f"
    else printf '%b' "$FAKE_COMMENTS"; fi ;;
  "repo clone "*)
    [ "$FAKE_CLONE" = fail ] && { echo "gh: HTTP 500" >&2; exit 1; }
    mkdir -p "$4"; exit 0 ;;
  *" --jq .merged")
    [ "$FAKE_MERGED" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_MERGED" ;;
  *" --jq .merge_commit_sha") echo "$FAKE_SHA" ;;
  *"select(.merged).merge_commit_sha") echo 2222222222222222222222222222222222222222 ;;
  # FAKE_REBASE: the named PR was rebase-merged, so its first parent is its own commit.
  *"/commits/$FAKE_SHA --jq .parents[0].sha")
    [ "$FAKE_REBASE" = 7 ] && { echo 4444444444444444444444444444444444444444; exit 0; }
    echo 1111111111111111111111111111111111111111 ;;
  *"/commits/2222222222222222222222222222222222222222 --jq .parents[0].sha")
    [ "$FAKE_REBASE" = 3 ] && { echo 6666666666666666666666666666666666666666; exit 0; }
    echo 3333333333333333333333333333333333333333 ;;
  *"/commits/4444444444444444444444444444444444444444/pulls "*) echo 7 ;;
  *"/commits/6666666666666666666666666666666666666666/pulls "*) echo 3 ;;
  *"/commits/"*"/pulls "*) ;;
  *"/contents/Cargo.toml?ref=3333333333333333333333333333333333333333"*)
    printf '%s' "$FAKE_START_CARGO" | base64 ;;
  *"/contents/package.json?ref=3333333333333333333333333333333333333333"*)
    printf '%s' "$FAKE_START_PKG" | base64 ;;
  *"/contents/CHANGELOG.md?ref=3333333333333333333333333333333333333333"*)
    printf '%s' "$FAKE_START_LOG" | base64 ;;
  *" --jq .base.ref") echo "$FAKE_BASE" ;;
  *" --jq .default_branch") echo "$FAKE_DEFAULT" ;;
  *"/commits/v0.1.7 --jq .sha")
    [ -n "$FAKE_RELEASE_BETWEEN" ] && { echo 5555555555555555555555555555555555555555; exit 0; }
    echo "gh: No commit found for SHA: v (HTTP 422)" >&2; exit 1 ;;
  *"/compare/3333333333333333333333333333333333333333...5555555555555555555555555555555555555555 "*) echo ahead ;;
  *"/compare/5555555555555555555555555555555555555555...$FAKE_SHA "*) echo ahead ;;
  *"/contents/Cargo.toml?ref=5555555555555555555555555555555555555555"*)
    printf '%s' "$FAKE_CARGO" | base64 ;;
  *"/contents/CHANGELOG.md?ref=5555555555555555555555555555555555555555"*)
    printf '%s' "$FAKE_BETWEEN_LOG" | base64 ;;
  *"/commits/v"*" --jq .sha")
    [ "$FAKE_TAG" = here ] && { echo "$FAKE_SHA"; exit 0; }
    [ "$FAKE_CREATE" = raced ] && { echo "$FAKE_SHA"; exit 0; }
    [ "$FAKE_TAG" = exists ] && { echo 1c83bed0000000000000000000000000000000a; exit 0; }
    [ "$FAKE_TAG" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "gh: No commit found for SHA: v (HTTP 422)" >&2; exit 1 ;;
  *"/commits/"*" --jq .parents[0].sha") echo 1111111111111111111111111111111111111111 ;;
  *"/contents/Cargo.toml?ref=1111111111111111111111111111111111111111"*)
    [ "$FAKE_BASE_CARGO" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_BASE_CARGO" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_BASE_CARGO" | base64 ;;
  *"user --jq .login"*) echo "$FAKE_LOGIN" ;;
  *"user/memberships/orgs/"*)
    [ "$FAKE_ROLE" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "$FAKE_ROLE" ;;
  *"/contents/package.json?ref=1111111111111111111111111111111111111111"*)
    base=${FAKE_BASE_PKG:-$FAKE_PKG}
    [ "$base" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$base" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$base" | base64 ;;
  *"/contents/package.json?"*)
    [ "$FAKE_PKG" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_PKG" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_PKG" | base64 ;;
  *"/contents/Cargo.toml?ref=main"*)
    [ "$FAKE_HEAD_CARGO" = error ] && { echo "gh: HTTP 502" >&2; exit 1; }
    printf '%s' "${FAKE_HEAD_CARGO:-$FAKE_CARGO}" | base64 ;;
  *"/contents/Cargo.toml?"*)
    [ "$FAKE_CARGO" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_CARGO" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_CARGO" | base64 ;;
  *" --jq .base.sha") echo "$FAKE_BASE_SHA" ;;
  *"/tags --paginate"*)
    [ "$FAKE_TAG_NAMES" = error ] && { echo "gh: HTTP 502" >&2; exit 1; }
    echo $FAKE_TAG_NAMES | tr ' ' '\n' ;;
  *"/contents/CHANGELOG.md?ref=$FAKE_BASE_SHA"*)
    [ "$FAKE_BASE_LOG" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s' "$FAKE_BASE_LOG" | base64 ;;
  *"/contents/CHANGELOG.md?ref=main"*)
    printf '%s' "${FAKE_HEAD_LOG:-$FAKE_LOG}" | base64 ;;
  *"/contents/CHANGELOG.md?"*)
    [ "$FAKE_LOG" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s' "$FAKE_LOG" | base64 ;;
  *"/contents/.github/workflows/ci.yml?"*)
    printf '%s' "$FAKE_CI_BODY" | base64 ;;
  *"/contents/.github/workflows/"*)
    printf '%s' "$FAKE_WORKFLOW_BODY" | base64 ;;
  *"/contents/.github/workflows?"*)
    [ "$FAKE_WORKFLOWS" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s\n' "$FAKE_WORKFLOWS" ;;
  *"/git/ref/tags/"*)
    [ "$FAKE_TAG" = exists ] && { echo '{}'; exit 0; }
    [ "$FAKE_TAG" = here ] && { echo '{}'; exit 0; }
    [ "$FAKE_TAG" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"/pulls?state=open"*) ;;
  *"/git/ref/heads/main"*) echo abc123 ;;
  *"/contents/CHANGELOG.md --input"*) cat >/dev/null ;;
  *"-X POST repos/o/r/pulls "*) cat >/dev/null; echo https://github.com/o/r/pull/9 ;;
  *"/git/refs "*)
    case "$FAKE_CREATE" in fail|raced) echo "gh: Reference already exists (HTTP 422)" >&2; exit 1 ;; esac
    echo '{}' ;;
  *"/contents/"*"/Cargo.toml?ref="*)
    p=$(echo "$*" | sed 's#.*/contents/##; s#/Cargo.toml?ref=.*##')
    case "$*" in *"?ref=1111111111111111111111111111111111111111"*) FAKE_MEMBER_DIR=${FAKE_PARENT_MEMBER_DIR:-$FAKE_MEMBER_DIR} ;; esac
    [ -f "$FAKE_MEMBER_DIR/$p/Cargo.toml" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    base64 <"$FAKE_MEMBER_DIR/$p/Cargo.toml" ;;
  *"/contents/"*"?ref="*)
    p=$(echo "$*" | sed 's#.*/contents/##; s#?ref=.*##')
    [ -d "$FAKE_MEMBER_DIR/$p" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    for d in "$FAKE_MEMBER_DIR/$p"/*/; do
      if [ -d "$d" ]; then echo "$p/$(basename "$d")"; fi
    done ;;
  *"issue list "*) echo '[]' ;;
  *"issue create "*) echo https://github.com/o/caller/issues/3 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
# The stub rein keeps its installed version in $LOG.rein, so list -l reads back
# what install wrote. FAKE_INSTALL=stale exits 0 and changes nothing;
# stale_once does so on the first install only.
cat >"$tmp/bin/rein" <<'STUB'
#!/bin/sh
# FAKE_CHECK=error makes rein check fail, as a broken caller does. The release
# script sets XDG_CONFIG_HOME for its candidate check only; FAKE_CANDIDATE_CHECK=error
# fails that one. A check is logged as "check", so no_write sees no install.
if [ "$1" = check ]; then
  echo "check $*" >>"$LOG"
  bad=$FAKE_CHECK
  [ -n "$XDG_CONFIG_HOME" ] && bad=$FAKE_CANDIDATE_CHECK
  # FAKE_PEER=manifest: a caller's peer import resolves only with the programs manifest.
  [ -n "$XDG_CONFIG_HOME" ] && [ "$FAKE_PEER" = manifest ] &&
    [ ! -f "$XDG_CONFIG_HOME/rein/programs/npm/package.json" ] &&
    { echo "error: unknown program \`q\`"; exit 1; }
  [ "$bad" = error ] && { echo "error: missing argument \`owner_decision\` in call to \`@p\`"; exit 1; }
  exit 0
fi
echo "rein $*" >>"$LOG"
# FAKE_INSTALL=settle: the new copy shows on the second read after install, as a
# store swapped in after the install returns does.
if [ "$1" = list ]; then
  if [ -f "$LOG.pending" ]; then
    n=$(( $(cat "$LOG.reads" 2>/dev/null || echo 0) + 1 ))
    echo "$n" >"$LOG.reads"
    [ "$n" -ge 2 ] && mv "$LOG.pending" "$LOG.rein"
  fi
  v=$(cat "$LOG.rein" 2>/dev/null || echo "$FAKE_INSTALLED")
  [ -n "$v" ] && echo "user  $v  ${FAKE_LIST_NAME:-p}  /fake/path"
  exit 0
fi
# FAKE_SWAP=<dir>: an install removes that dir, as an install swaps the program out.
[ "$1" = install ] && [ -n "$FAKE_SWAP" ] && rm -rf "$FAKE_SWAP"
tries=$(( $(cat "$LOG.tries" 2>/dev/null || echo 0) + 1 ))
echo "$tries" >"$LOG.tries"
[ "$FAKE_INSTALL" = fail ] && { echo "rein: install failed" >&2; exit 1; }
[ "$FAKE_INSTALL" = stale ] && { echo "nothing changed"; exit 0; }
[ "$FAKE_INSTALL" = stale_once ] && [ "$tries" = 1 ] && { echo "nothing changed"; exit 0; }
[ "$FAKE_INSTALL" = warn ] && echo "error-ex: harmless, exit 0"
ver=${3##*#}
if [ "$FAKE_INSTALL" = settle ]; then echo "${ver#v}" >"$LOG.pending"; rm -f "$LOG.reads"; fi
[ "$FAKE_INSTALL" = settle ] || echo "${ver#v}" >"$LOG.rein"
# The install writes the manifest pin of the program, unless FAKE_PIN=stale leaves it.
# The spec is name@github:..., and the pin keeps only the github: part, as pnpm does.
pname=$(printf '%s' "$FAKE_PKG" | sed 's/.*"name":"\([^"]*\)".*/\1/')
# FAKE_PIN=git writes the git+https://github.com/o/r.git#tag form instead.
spec=${3#*github:}
pin="github:$spec"
[ "$FAKE_PIN" = git ] && pin="git+https://github.com/${spec%%#*}.git#${spec##*#}"
[ "$FAKE_PIN" = stale ] || printf '{"dependencies":{"%s":"%s"}}\n' "$pname" "$pin" >"$REIN_PROGRAMS_DIR/../package.json"
echo "installed"
STUB
# The stub cargo lists its last install as "<crate> <tag>:", as cargo does.
# FAKE_CARGO_INSTALL=stale and stale_once work as for rein.
cat >"$tmp/bin/git" <<'STUB'
#!/bin/sh
echo "git $*" >>"$LOG"
STUB
cat >"$tmp/bin/cargo" <<'STUB'
#!/bin/sh
echo "cargo $*" >>"$LOG"
if [ "$1" = install ] && [ "$2" = --list ]; then
  cat "$LOG.cargo" 2>/dev/null
  exit 0
fi
[ "$FAKE_CARGO_INSTALL" = fail ] && { echo "cargo: install failed" >&2; exit 1; }
tries=$(( $(cat "$LOG.ctries" 2>/dev/null || echo 0) + 1 ))
echo "$tries" >"$LOG.ctries"
crate=""; tag=""; prev=""
for a in "$@"; do
  [ "$prev" = --tag ] && tag=$a
  crate=$a; prev=$a
done
[ "$FAKE_CARGO_INSTALL" = stale ] && { echo "nothing changed"; exit 0; }
[ "$FAKE_CARGO_INSTALL" = stale_once ] && [ "$tries" = 1 ] && { echo "nothing changed"; exit 0; }
echo "$crate $tag:" >"$LOG.cargo"
echo "installed"
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/rein" "$tmp/bin/git" "$tmp/bin/cargo"

PR=https://github.com/o/r/pull/7
SHA=0123456789abcdef0123456789abcdef01234567
REIN_PKG='{"name":"p","version":"0.15.0","engines":{"rein":"^0.1.2"},"files":["**/*.rein"]}'
OLD_REIN_PKG='{"name":"p","version":"0.14.0","engines":{"rein":"^0.1.2"},"files":["**/*.rein"]}'
FILES_PKG='{"name":"p","version":"0.15.0","files":["lib/","x.rein"]}'
NOT_REIN_PKG='{"name":"p","version":"0.15.0","engines":{"node":">=20"},"files":["dist/"]}'
# Cargo.toml and workflow fixtures of the Rust case, with real newlines.
WS_CARGO=$(printf '[workspace]\nmembers = ["crates/*"]\n\n[workspace.package]\nversion = "0.1.6"\n')
PKG_CARGO=$(printf '[package]\nname = "r"\nversion = "2.0.0"\n')
NO_VER_CARGO=$(printf '[workspace]\nmembers = []\n')
# The parent of the merge commit: the same version means no bump.
OLD_WS_CARGO=$(printf '[workspace.package]\nversion = "0.1.5"\n')
SAME_WS_CARGO=$WS_CARGO
TAG_WF=$(printf 'on:\n  push:\n    tags: ["v*"]\n')
LIST_WF=$(printf 'on:\n  push:\n    tags:\n      - "v*"\n')
NO_TAG_WF=$(printf 'on: [push]\n')
COMMENT_WF=$(printf 'on:\n  push:\n    # tags: ["v*"]\n    branches: [main]\n')
BRANCH_LIST_WF=$(printf 'on:\n  push:\n    branches:\n      - v*\n')
REGEX_WF=$(printf "on:\n  push:\n    tags:\n      - 'v[0-9]+.[0-9]+.[0-9]+'\n")
INLINE_REGEX_WF=$(printf "on:\n  push:\n    tags: ['v[0-9]+.[0-9]+.[0-9]+', 'x']\n")
DIGIT_WF=$(printf "on:\n  push:\n    tags:\n      - '[0-9]+.[0-9]+'\n")
# CHANGELOG.md of the parent and of the merge commit: the merge adds 0.2.0.
LOG_OLD=$(printf '# Changelog\n\n## [Unreleased]\n\n## [0.1.6] - 2026-11-01\n')
LOG_NEW=$(printf '# Changelog\n\n## [Unreleased]\n\n## [0.2.0] - 2026-11-24\n\n## [0.1.6] - 2026-11-01\n')
LOG_UNRELEASED=$(printf '# Changelog\n\n## [Unreleased]\n\n- a fix\n\n## [0.1.6] - 2026-11-01\n')
LOG_SHIPPED=$(printf '# Changelog\n\n## [Unreleased]\n\n## [0.1.7] - 2026-11-02\n\n- a fix\n\n## [0.1.6] - 2026-11-01\n')
LOG_BACKFILL=$(printf '# Changelog\n\n## [0.1.6] - 2026-11-01\n\n## [0.1.5] - 2026-10-01\n')
LOG_RENAMED=$(printf '# Changelog\n\n## [0.1.5] - 2026-11-24\n')
LOG_MULTI=$(printf '# Changelog\n\n## [0.3.0] - 2026-11-24\n\n## [0.2.0] - 2026-11-23\n\n## [0.1.6] - 2026-11-01\n')
# A release.yml that reads the version from the tag: GITHUB_REF_NAME in its env.
REF_WF=$(printf 'on:\n  push:\n    tags: ["v*"]\nenv:\n  V: ${{ github.ref_name }}\n')
V1_WF=$(printf "on:\n  push:\n    tags:\n      - v1.*\n")
BANG_WF=$(printf "on:\n  push:\n    tags:\n      - '!v1.*'\n")
VENDOR_WF=$(printf "on:\n  push:\n    tags:\n      - 'vendor-*'\n      - 'verified-*'\n")
DOCKER_WF=$(printf 'on:\n  push:\n    branches: [main]\njobs:\n  b:\n    steps:\n      - with:\n          tags: v*\n')
SCOPED_PKG='{"name":"@acme/p","version":"0.15.0","engines":{"rein":"^0.1.2"},"files":["**/*.rein"]}'
# Workflows that do not derive the version from the tag. Each is a v-tag release.
CI_REF=$(printf "on:\n  push:\n    tags: ['v*']\nconcurrency: \${{ github.ref }}\n")
CONC_GROUP_WF=$(printf "on:\n  push:\n    tags: ['v*']\nconcurrency:\n  group: rel-\${{ github.ref }}\n")
IF_REF_WF=$(printf "on:\n  push:\n    tags: ['v*']\njobs:\n  r:\n    if: github.ref == 'refs/tags/v1'\n")
TYPE_WF=$(printf "on:\n  push:\n    tags: ['v*']\nenv:\n  T: \$GITHUB_REF_TYPE\n")
MAIN_WF=$(printf "on:\n  push:\n    tags: ['v*']\njobs:\n  r:\n    if: github.ref == 'refs/heads/main'\n")
# Derive the version from the tag in another form.
POS_REFS_WF=$(printf "on:\n  push:\n    tags: ['v*']\nenv:\n  V: \${GITHUB_REF#refs/tags/v}\n")
# Changelogs with a lower base heading, and a first release with no base at all.
LOG_014=$(printf '# Changelog\n\n## [0.1.4] - 2026-10-01\n')
LOG_015=$(printf '# Changelog\n\n## [0.1.5] - 2026-11-01\n\n## [0.1.4] - 2026-10-01\n')
LOG_FIRST=$(printf '# Changelog\n\n## [0.1.6] - 2026-11-01\n')
WF=.github/workflows/release.yml
# A virtual workspace: no version at the root, the version in each member.
VIRTUAL_CARGO=$(printf '[workspace]\nmembers = ["core", "packages/sdk-rust"]\nresolver = "2"\n')
GLOB_CARGO=$(printf '[workspace]\nmembers = ["packages/*"]\n')
MEMBER_CORE=$(printf '[package]\nname = "polyhook-core"\nversion = "0.1.0"\n')
MEMBER_SDK=$(printf '[package]\nname = "polyhook-sdk"\nversion = "0.1.0"\n')
MEMBER_SDK_NEW=$(printf '[package]\nname = "polyhook-sdk"\nversion = "0.2.0"\n')
TAG_VER_WF=$(printf "on:\n  push:\n    tags: ['v*']\nenv:\n  V: \${GITHUB_REF_NAME#v}\n")
# The merge adds 0.2.1; the newest v tag is v0.2.0.
LOG_021=$(printf '# Changelog\n\n## [Unreleased]\n\n## [0.2.1] - 2026-11-24\n\n## [0.1.6] - 2026-11-01\n')
mkdir -p "$tmp/poly-ok/core" "$tmp/poly-ok/packages/sdk-rust" "$tmp/poly-glob/packages/sdk-rust" \
  "$tmp/poly-differ/core" "$tmp/poly-differ/packages/sdk-rust" "$tmp/poly-none"
printf '%s\n' "$MEMBER_CORE" >"$tmp/poly-ok/core/Cargo.toml"
printf '%s\n' "$MEMBER_SDK" >"$tmp/poly-ok/packages/sdk-rust/Cargo.toml"
printf '%s\n' "$MEMBER_SDK" >"$tmp/poly-glob/packages/sdk-rust/Cargo.toml"
printf '%s\n' "$MEMBER_CORE" >"$tmp/poly-differ/core/Cargo.toml"
printf '%s\n' "$MEMBER_SDK_NEW" >"$tmp/poly-differ/packages/sdk-rust/Cargo.toml"

# check <name> <text the output must hold> <exit code> <url> [VAR=value ...]
# The programs dir is $programs, else an empty dir, so no caller is checked.
# The script is $rel, else the repo's; the pr-merge dir is the repo's unless set.
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  mkdir -p "$tmp/empty"
  rm -f "$tmp/log.rein" "$tmp/log.tries" "$tmp/log.cargo" "$tmp/log.ctries"
  rm -f "$tmp/log.pending" "$tmp/log.reads"
  out=$(env -u XDG_CONFIG_HOME PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    RELEASE_REREAD_SECONDS=0 \
    FAKE_SHA="$SHA" FAKE_PKG="$REIN_PKG" FAKE_TAG=absent FAKE_CREATE=ok \
    FAKE_BASE_PKG="$OLD_REIN_PKG" FAKE_START_PKG="$OLD_REIN_PKG" \
    FAKE_BASE=main FAKE_DEFAULT=main \
    FAKE_CARGO=missing FAKE_BASE_CARGO=missing FAKE_WORKFLOWS=missing FAKE_WORKFLOW_BODY= \
    FAKE_LOG=missing FAKE_BASE_LOG=missing FAKE_TAG_NAMES= FAKE_CI_BODY= \
    FAKE_BASE_SHA=1111111111111111111111111111111111111111 \
    FAKE_LOGIN=o FAKE_ROLE=missing \
    FAKE_CARGO_INSTALL=ok FAKE_INSTALLED= \
    FAKE_INSTALL=ok FAKE_MEMBER_DIR="$tmp/none" \
    REIN_PROGRAMS_DIR="${programs:-$tmp/empty}" REIN_PR_MERGE_DIR="$PWD" "$@" \
    bash "${rel:-scripts/release-rein-program.sh}" "$url" 2>&1)
  code=$?
  out_last=$(printf '%s\n' "$out" | tail -n 1)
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

# last_is <name> <prefix>: the last output line of the last check starts with prefix.
last_is() {
  case $out_last in
    "$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: want last line '$2', got '$out_last'"; fail=1 ;;
  esac
}

# lacks <name> <text>: the output of the last check does not hold text.
lacks() {
  case $out in
    *"$2"*) echo "FAIL $1: output holds '$2'"; fail=1 ;;
    *) echo "ok   $1" ;;
  esac
}

# no_write <name>: the last run made no tag write and no install.
no_write() {
  if grep -q -e '-f ref=' -e '^rein ' -e '^cargo ' "$tmp/log"; then
    echo "FAIL $1: a tag or install call was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# logged <name> <fixed text>: the last run made a call with that text.
logged() {
  if grep -q -F -- "$2" "$tmp/log"; then
    echo "ok   $1"
  else
    echo "FAIL $1: no call with '$2'"; fail=1
  fi
}

# not_logged <name> <fixed text>: the last run made no call with that text.
not_logged() {
  if grep -q -F -- "$2" "$tmp/log"; then
    echo "FAIL $1: a call with '$2'"; fail=1
  else
    echo "ok   $1"
  fi
}

# no_install <name>: the last run made no rein or cargo call at all.
no_install() {
  if grep -q -e '^rein ' -e '^cargo ' "$tmp/log"; then
    echo "FAIL $1: an install call was made"; fail=1
  else
    echo "ok   $1"
  fi
}

# installs <name> <count>: the last run made <count> install calls.
installs() {
  n=$(grep -c -e '^rein install' -e '^cargo install --git' \
    -e '^cargo install --force --git' "$tmp/log")
  if [ "$n" = "$2" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want $2 install calls, got $n"; fail=1
  fi
}

check "no URL prints usage and exits 2" 'usage: release-rein-program.sh' 2 ""
check "a non-PR URL prints usage and exits 2" 'usage: release-rein-program.sh' 2 \
  "https://example.com/x"
check "an owner/repo#N ref reads like the URL" 'skipped: not merged' 0 o/r#7 \
  FAKE_MERGED=false
check "a PR that is not merged is skipped" 'skipped: not merged' 0 "$PR" \
  FAKE_MERGED=false
check "a part of a split stack that is not the last defers" \
  'deferred: part 1 of 2' 0 "$PR" FAKE_COMMENTS='🤖 Split: part 1 of 2 of https://github.com/o/r/pull/3\n'
no_write "a deferred part makes no tag and no install"
check "the last part of a split stack releases" 'released: v0.15.0' 0 "$PR" \
  FAKE_COMMENTS='🤖 Split: part 2 of 2 of https://github.com/o/r/pull/3\n'
check "a PR with no split comment is not deferred" 'released: v0.15.0' 0 "$PR"
check "an unbumped PR between the parts does not tag the partial stack" \
  'skipped: version 0.15.0 not bumped' 0 "$PR" FAKE_BASE_PKG="$REIN_PKG"
no_write "an unbumped PR makes no tag and no install"
check "the last part tags the version that part 1 bumped" 'released: v0.15.0' 0 "$PR" \
  FAKE_BASE_PKG="$REIN_PKG" \
  FAKE_COMMENTS='🤖 Split: part 2 of 2. Parts in order: https://github.com/o/r/pull/3 https://github.com/o/r/pull/7\n'
check "a rebase merge compares with the commit before the whole PR" \
  'released: v0.15.0' 0 "$PR" FAKE_REBASE=7
check "a rebase-merged part 1 does not hide the stack's bump" 'released: v0.15.0' 0 "$PR" \
  FAKE_REBASE=3 \
  FAKE_COMMENTS='🤖 Split: part 2 of 2. Parts in order: https://github.com/o/r/pull/3 https://github.com/o/r/pull/7\n'
check "a stacked PR merged into its parent is skipped" \
  'skipped: not merged into main' 0 "$PR" FAKE_BASE=feat/parent
no_write "a stacked PR merged into its parent makes no tag and no install"
no_write "a PR that is not merged makes no tag and no install"
check "an API error on the merged read fails" 'failed:' 1 "$PR" FAKE_MERGED=error
check "a repo with no package.json is not a rein program" \
  'skipped: not a rein program' 0 "$PR" FAKE_PKG=missing
no_write "a repo with no package.json makes no tag and no install"
check "an API error on package.json fails" 'failed: read package.json' 1 "$PR" \
  FAKE_PKG=error
check "a package.json with no rein engine or .rein file is not a rein program" \
  'skipped: not a rein program' 0 "$PR" FAKE_PKG="$NOT_REIN_PKG"
no_write "a non-rein repo makes no tag and no install"
check "a .rein entry in files alone is a rein program" 'released: v0.15.0' 0 "$PR" \
  FAKE_PKG="$FILES_PKG"
check "an existing tag is skipped and never moved" 'skipped: tag v0.15.0 exists' 0 \
  "$PR" FAKE_TAG=exists
no_write "an existing tag makes no tag write and no install"
check "an unbumped rein version with its tag warns it is unreleased" \
  'warning: merged change is unreleased; version 0.15.0 not bumped' 0 "$PR" \
  FAKE_TAG=exists FAKE_BASE_PKG="$REIN_PKG"
last_is "the rein tag skip stays the last line" 'skipped: tag v0.15.0 exists'
check "a bumped rein version with its tag does not warn" 'skipped: tag v0.15.0 exists' 0 \
  "$PR" FAKE_TAG=exists FAKE_BASE_PKG="$OLD_REIN_PKG"
lacks "a bumped rein version with its tag has no warning" 'warning:'
check "a base package.json read error with an existing tag fails" \
  'failed: read base package.json' 1 "$PR" FAKE_TAG=exists FAKE_BASE_PKG=error
no_write "a failed base read makes no tag write and no install"
check "an API error on the tag read fails" 'failed: read tag v0.15.0' 1 "$PR" \
  FAKE_TAG=error
no_write "a failed tag read makes no tag write and no install"
# A tag already at this merge commit is this release: installed when missing.
check "an earlier tag at this merge commit is released" \
  'released: v0.15.0 (tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here
last_is "the earlier tag release line is the last line" \
  'released: v0.15.0 (tagged earlier at this merge commit)'
installs "an earlier tag is installed once" 1
not_logged "an earlier tag is not made again" "-f ref=refs/tags/v0.15.0"
lacks "an earlier tag prints no new tag line" 'tagged: v0.15.0'
check "an earlier tag with its version installed runs no install" \
  'released: v0.15.0 (tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here \
  FAKE_INSTALLED=0.15.0
installs "an installed earlier tag makes no install call" 0
check "an earlier tag with a newer version installed is not downgraded" \
  'released: v0.15.0 (tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here \
  FAKE_INSTALLED=0.16.0
installs "a newer installed version gets no install call" 0
check "an earlier tag whose install leaves the old version fails" \
  'installed 0.7.0 not 0.15.0' 1 "$PR" FAKE_TAG=here FAKE_INSTALL=stale \
  FAKE_INSTALLED=0.7.0
check "an earlier tag with a stale first install is retried and released" \
  'released: v0.15.0 (tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here \
  FAKE_INSTALL=stale_once FAKE_INSTALLED=0.7.0
check "a rust tag at this merge commit is released" \
  'released: v0.1.6 (tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
logged "the rust earlier tag installs by its tag" \
  'cargo install --git https://github.com/o/r --tag v0.1.6 --locked r'
check "a tag-only release at this merge commit is released" \
  'released: v0.2.0 (tag only, release.yml publishes; tagged earlier at this merge commit)' 0 "$PR" FAKE_TAG=here \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF \
  FAKE_TAG_NAMES="v0.2.0 v0.1.6" FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a tag-only rerun at this merge commit makes no tag and no install"
check "a tag read error in a tag-only rerun fails" 'failed: read tag v0.2.0' 1 "$PR" \
  FAKE_TAG=error FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF \
  FAKE_TAG_NAMES="v0.2.0 v0.1.6" FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a failed tag read in a tag-only rerun makes no tag and no install"
check "a released program is tagged then installed" 'released: v0.15.0' 0 "$PR"
logged "the tag is made on the merge commit" \
  "-f ref=refs/tags/v0.15.0 -f sha=$SHA"
logged "the release installs by its git tag under the package name" \
  'rein install -g p@github:o/r#v0.15.0'
not_logged "the release does not install under the repo name" "rein install -g github:o/r"
check "a failed tag create fails and installs nothing" 'failed: create tag v0.15.0' 1 \
  "$PR" FAKE_CREATE=fail
if grep -q '^rein ' "$tmp/log"; then
  echo "FAIL a failed tag create makes no install"; fail=1
else
  echo "ok   a failed tag create makes no install"
fi
check "a failed install fails and names the tag for a hand install" \
  'install it by hand: rein install -g p@github:o/r#v0.15.0' 1 "$PR" FAKE_INSTALL=fail
check "an install that exits 0 and prints error-ex is released" \
  'released: v0.15.0' 0 "$PR" FAKE_INSTALL=warn
check "an install that leaves the old version fails and names it" \
  'failed: tag v0.15.0 created; installed 0.7.0 not 0.15.0; install it by hand: rein install -g p@github:o/r#v0.15.0' \
  1 "$PR" FAKE_INSTALL=stale FAKE_INSTALLED=0.7.0
installs "a stale install is retried once, then fails" 2
check "a failed version check prints the captured install output" \
  'nothing changed' 1 "$PR" FAKE_INSTALL=stale FAKE_INSTALLED=0.7.0
check "a stale first install is retried and released" 'released: v0.15.0' 0 "$PR" \
  FAKE_INSTALL=stale_once FAKE_INSTALLED=0.7.0
installs "a retried install runs twice" 2
# A copy that shows only after a re-read is released on the first install.
check "an install whose copy shows after one re-read is released without a retry" \
  'released: v0.15.0' 0 "$PR" FAKE_INSTALL=settle FAKE_INSTALLED=0.7.0
installs "a settling install runs once" 1
check "an install with no installed copy reports none" \
  'installed none not 0.15.0' 1 "$PR" FAKE_INSTALL=stale
# The install runs but the manifest pin stays at the old tag: the release fails.
rm -rf "$tmp/pin"
mkdir -p "$tmp/pin/node_modules"
printf '%s\n' '{"dependencies":{"p":"github:o/r#v0.14.0"}}' >"$tmp/pin/package.json"
programs="$tmp/pin/node_modules" check "an install that leaves the manifest pin at an old tag fails" \
  'failed: tag v0.15.0 created; manifest pin for p is v0.14.0, not v0.15.0' 1 "$PR" \
  FAKE_PIN=stale
lacks "a stale manifest pin prints no installed line" 'installed: '
lacks "a stale manifest pin prints no released line" 'released: '
installs "a stale manifest pin runs the install once" 1
# pnpm may write the pin as git+https://github.com/o/r.git#tag: it still names the tag.
check "a git+https manifest pin that names the tag is released" 'released: v0.15.0' 0 "$PR" \
  FAKE_PIN=git FAKE_INSTALLED=0.7.0

check "a regex-style list tag pattern is released" 'released: v0.1.6' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$REGEX_WF"
logged "a regex-style tag is made on the merge commit" \
  "-f ref=refs/tags/v0.1.6 -f sha=$SHA"
check "a regex-style inline tag pattern is released" 'released: v0.1.6' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$INLINE_REGEX_WF"
check "a non-v regex list tag pattern is skipped" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$DIGIT_WF"
no_install "a non-v regex tag pattern makes no install"

# ref_check <name> <want> <workflow text>: a tag-only release of one workflow.
ref_check() {
  check "$1" "$2" 0 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
    FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_OLD" \
    FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$3"
}
SKIP_REF='skipped: release workflow does not take the version from the tag'
ref_check "a tag-only release is proved by GITHUB_REF_NAME" \
  'released: v0.2.0 (tag only, release.yml publishes)' "$REF_WF"
ref_check "a GITHUB_REF tag strip is a proof" \
  'released: v0.2.0 (tag only, release.yml publishes)' "$POS_REFS_WF"
ref_check "a concurrency group on github.ref is no proof" "$SKIP_REF" "$CI_REF"
ref_check "a concurrency group key on github.ref is no proof" "$SKIP_REF" "$CONC_GROUP_WF"
ref_check "an if on a refs/tags condition is no proof" "$SKIP_REF" "$IF_REF_WF"
ref_check "GITHUB_REF_TYPE alone is no proof" "$SKIP_REF" "$TYPE_WF"
ref_check "a refs/heads main condition is no proof" "$SKIP_REF" "$MAIN_WF"

# ci.yml sorts before release.yml: a proof in any v-tag workflow counts.
check "a proving release.yml beside a concurrency-only ci.yml is released" \
  'released: v0.2.0 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_LOG="$LOG_OLD" \
  FAKE_WORKFLOWS="$(printf '.github/workflows/ci.yml\n.github/workflows/release.yml')" \
  FAKE_CI_BODY="$CI_REF" FAKE_WORKFLOW_BODY="$REF_WF"
check "a ci.yml with github.ref and no other workflow is skipped" "$SKIP_REF" 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_OLD" \
  FAKE_WORKFLOWS=".github/workflows/ci.yml" FAKE_CI_BODY="$CI_REF"

# With no base heading and no tag, only the heading equal to the Cargo version
# may release.
check "a first release with a heading above the Cargo version is skipped" \
  'skipped: first release needs a tag or a CHANGELOG heading to compare with' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a first release with a higher heading makes no tag"
check "a first release whose heading equals the Cargo version is tagged" \
  'released: v0.1.6 (tag only, release.yml publishes)' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_FIRST" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"

# The heading must not be lower than the Cargo version.
check "a heading below the Cargo version is skipped" \
  'skipped: changelog version 0.1.5 below cargo version 0.1.6' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_015" FAKE_BASE_LOG="$LOG_014" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a heading below the Cargo version makes no tag"

check "a scoped package is read back by its name without the scope" \
  'released: v0.15.0' 0 "$PR" FAKE_PKG="$SCOPED_PKG"
check "a scoped package listed with its scope is read back" \
  'released: v0.15.0' 0 "$PR" FAKE_PKG="$SCOPED_PKG" FAKE_LIST_NAME=@acme/p
check "a scoped package that rein does not list fails the read back" \
  'installed none not 0.15.0' 1 "$PR" FAKE_PKG="$SCOPED_PKG" FAKE_LIST_NAME=other

check "a rust workspace with a v* tag workflow is released" 'released: v0.1.6' 0 \
  "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
logged "the rust tag is made on the merge commit" \
  "-f ref=refs/tags/v0.1.6 -f sha=$SHA"
logged "the rust release installs with cargo from its tag" \
  'cargo install --git https://github.com/o/r --tag v0.1.6 --locked r'
check "a rust workspace beside a non-rein package.json is released" \
  'released: v0.1.6' 0 "$PR" FAKE_PKG="$NOT_REIN_PKG" FAKE_CARGO="$WS_CARGO" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
check "a [package] crate is released at its own version" 'released: v2.0.0' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$PKG_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
OTHER_CARGO=$(printf '[package]\nname = "other"\nversion = "2.0.0"\n')
check "a [package] crate is released under its own name" 'released: v2.0.0' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$OTHER_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
logged "a [package] crate installs by its own name" \
  'cargo install --git https://github.com/o/r --tag v2.0.0 --locked other'
check "a v* prefix match such as dev* is not a release" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$(printf 'on:\n  push:\n    tags: [dev*]\n')"
check "a list-form v* tag workflow is released" 'released: v0.1.6' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$LIST_WF"
check "a rust version bumped from the parent is released" 'released: v0.1.6' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$OLD_WS_CARGO" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
check "a rust version not bumped from the parent is skipped" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
  FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
last_is "the rust not-bumped skip stays the last line" 'skipped: version 0.1.6 not bumped'
STACK_LAST='🤖 Split: part 2 of 2. Parts in order: https://github.com/o/r/pull/3 https://github.com/o/r/pull/7\n'
check "the last part releases a bump that an earlier part holds" 'released: v0.1.6' 0 \
  "$PR" FAKE_COMMENTS="$STACK_LAST" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
  FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_START_CARGO="$OLD_WS_CARGO" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
check "the last part releases a heading that an earlier part holds" 'released: v0.2.0' 0 \
  "$PR" FAKE_COMMENTS="$STACK_LAST" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
  FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_START_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_NEW" FAKE_START_LOG="$LOG_OLD" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
# Another release (v0.1.7) lands after part 1: it must not hide the stack's notes.
LOG_PART2=$(printf '# Changelog\n\n## [Unreleased]\n\n- second part\n\n## [0.1.7] - 2026-11-02\n\n- a fix\n\n## [0.1.6] - 2026-11-01\n')
NEW_WS_CARGO=$(printf '[workspace.package]\nversion = "0.1.7"\n')
for cargo in "$WS_CARGO" "$NEW_WS_CARGO"; do
  check "another release between the parts still opens a release PR" \
    'due: https://github.com/o/r/pull/9' 0 "$PR" FAKE_COMMENTS="$STACK_LAST" \
    FAKE_PKG=missing FAKE_CARGO="$cargo" FAKE_START_CARGO="$SAME_WS_CARGO" \
    FAKE_RELEASE_BETWEEN=yes FAKE_TAG_NAMES='v0.1.6 v0.1.7' \
    FAKE_START_LOG="$LOG_OLD" FAKE_BETWEEN_LOG="$LOG_SHIPPED" FAKE_LOG="$LOG_PART2" \
    FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
done
STRANGER='[{"user":{"login":"stranger"},"body":"🤖 Split: part 1 of 9. Parts in order: https://github.com/o/r/pull/3"}]'
OWN='[{"user":{"login":"o"},"body":"🤖 Split: part 1 of 2. Parts in order: https://github.com/o/r/pull/7"}]'
check "a stranger's split comment does not defer" 'released: v0.15.0' 0 "$PR" \
  FAKE_COMMENTS_JSON="$STRANGER"
check "the own split comment defers" 'deferred: part 1 of 2' 0 "$PR" \
  FAKE_COMMENTS_JSON="$OWN"
check "a not-bumped version names the next patch version" \
  'skipped: version 0.1.6 not bumped; next version is 0.1.7' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
last_is "the next-version skip stays the last line" \
  'skipped: version 0.1.6 not bumped; next version is 0.1.7'
# A suffixed version has no plain next patch: it is skipped with no next version.
SUFFIX_WS_CARGO=$(printf '[workspace]\nmembers = ["crates/*"]\n\n[workspace.package]\nversion = "0.1.6-rc1"\n')
check "a suffixed not-bumped version is skipped without a next version" \
  'skipped: version 0.1.6-rc1 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$SUFFIX_WS_CARGO" FAKE_BASE_CARGO="$SUFFIX_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
last_is "the suffixed skip stays the last line" 'skipped: version 0.1.6-rc1 not bumped'
check "a rust version not bumped from the parent warns it is unreleased" \
  'warning: merged change is unreleased; version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a rust version not bumped makes no tag and no install"
check "an unchanged rust version with its tag names the tag" \
  'skipped: v0.1.6 already tagged at 1c83bed' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_TAG=exists
check "an unchanged rust version with its tag warns it is unreleased" \
  'warning: merged change is unreleased; version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_TAG=exists
last_is "the rust tagged skip stays the last line" 'skipped: v0.1.6 already tagged at 1c83bed'
no_write "an already tagged version makes no tag and no install"
check "a tag lookup error fails" 'failed: read tag v0.1.6' 1 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_TAG=error
check "an unbumped rust version takes the new CHANGELOG heading" \
  'released: v0.2.0 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
logged "the CHANGELOG version is tagged on the merge commit" \
  "-f ref=refs/tags/v0.2.0 -f sha=$SHA"
no_install "a CHANGELOG tag-only release makes no cargo install"
check "a CHANGELOG heading the parent already had is not a bump" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_OLD" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "an old CHANGELOG heading makes no tag and no install"
check "an Unreleased CHANGELOG entry is not a version" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_UNRELEASED" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "an Unreleased entry makes no tag and no install"
check "new Unreleased notes make a release due when the tag sets the version" \
  'due: https://github.com/o/r/pull/9' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_UNRELEASED" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES="v0.1.5 v0.1.6" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$REF_WF"
last_is "the due line is the last line" 'due: https://github.com/o/r/pull/9'
logged "the release pull request is on the release branch" 'refs/heads/release/v0.1.7'
no_install "a due release makes no install"
check "release notes in a repo with no v tag ask for the first tag" \
  'has no plain vX.Y.Z tag. The first release is by hand: put the notes' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_UNRELEASED" FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES= \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a repo with no v tag gets no pull request"
# due_check <name> <version> <Cargo.toml> <default branch changelog> <tags>
#   [<default branch Cargo.toml>]
due_check() {
  check "$1" 'due: https://github.com/o/r/pull/9' 0 "$PR" FAKE_PKG=missing \
    FAKE_CARGO="$3" FAKE_BASE_CARGO="$3" FAKE_LOG="$LOG_UNRELEASED" \
    FAKE_BASE_LOG="$LOG_OLD" FAKE_HEAD_LOG="$4" FAKE_TAG_NAMES="$5" \
    FAKE_HEAD_CARGO="${6:-}" \
    FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
  logged "$1: v$2" "refs/heads/release/v$2 "
}
CARGO_020=$(printf '[workspace.package]\nversion = "0.2.0"\n')
LOG_UNTAGGED=$(printf '# Changelog\n\n## [Unreleased]\n\n- a fix\n\n## [0.2.0] - 2026-11-02\n')
due_check "a due version is never below the Cargo version" 0.2.0 "$CARGO_020" "$LOG_UNRELEASED" v0.1.6
due_check "a due version is above an untagged heading" 0.2.1 "$WS_CARGO" "$LOG_UNTAGGED" v0.1.6
due_check "a placeholder Cargo version stops nothing" 0.1.7 \
  "$(printf '[workspace.package]\nversion = "0.0.0-dev"\n')" "$LOG_UNRELEASED" v0.1.6
due_check "a later Cargo bump counts" 0.2.0 "$WS_CARGO" "$LOG_UNRELEASED" v0.1.6 "$CARGO_020"
PRE_CARGO=$(printf '[workspace.package]\nversion = "0.2.0-rc.1"\n')
due_check "a suffixed Cargo version leads to its plain version" 0.2.0 "$PRE_CARGO" "$LOG_UNRELEASED" v0.1.6
due_check "a -dev version of the next patch does too" 0.1.7 \
  "$(printf '[workspace.package]\nversion = "0.1.7-dev"\n')" "$LOG_UNRELEASED" v0.1.6
META_CARGO=$(printf '[workspace.package]\nversion = "0.2.0+1.1.1"\n')
due_check "build metadata is no part of a due version" 0.2.0 "$META_CARGO" "$LOG_UNRELEASED" v0.1.6
check "a heading equals a Cargo version with build metadata" \
  'released: v0.2.0 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$META_CARGO" FAKE_BASE_CARGO="$META_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
check "a failed tags read names its cause and the next step" \
  'failed: read tags: gh: HTTP 502. The merge stands, and no release was made. Run pr-merge again on the merged pull request. Run code: ' \
  1 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$WS_CARGO" \
  FAKE_LOG="$LOG_UNRELEASED" FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES=error \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
check "a heading of the plain version is above the suffixed Cargo version" \
  'released: v0.2.0 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$PRE_CARGO" FAKE_BASE_CARGO="$PRE_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
check "a failed Cargo.toml read names its cause and the next step" \
  'failed: read Cargo.toml of main: gh: HTTP 502. The merge stands, and no release was made. Run pr-merge again on the merged pull request. Run code: ' \
  1 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$WS_CARGO" \
  FAKE_LOG="$LOG_UNRELEASED" FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES=v0.1.6 \
  FAKE_HEAD_CARGO=error FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
check "a merge that only removes one of two notes makes no release due" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$WS_CARGO" FAKE_LOG="$LOG_UNRELEASED" \
  FAKE_BASE_LOG="$(printf '%s' "$LOG_UNRELEASED" | sed 's/^- a fix$/- a fix\n- b/')" \
  FAKE_TAG_NAMES=v0.1.6 FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
mkdir -p "$tmp/same/core" "$tmp/same/packages/sdk-rust" "$tmp/apart/core" "$tmp/apart/packages/sdk-rust"
for d in same apart; do printf '[package]\nname = "a"\nversion = "0.2.0"\n' | tee "$tmp/$d/core/Cargo.toml" >"$tmp/$d/packages/sdk-rust/Cargo.toml"; done
printf '[package]\nname = "b"\nversion = "0.1.6"\n' >"$tmp/apart/core/Cargo.toml"
check "a merge that gives the members one version is released" 'released: v0.2.0' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$VIRTUAL_CARGO" FAKE_BASE_CARGO="$VIRTUAL_CARGO" \
  FAKE_MEMBER_DIR="$tmp/same" FAKE_PARENT_MEMBER_DIR="$tmp/apart" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
check "a Cargo version below the newest tag is never released" \
  'skipped: version 0.1.6 is below the newest tag v0.3.0. When that tag already has this merge, do nothing. Else set' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$OLD_WS_CARGO" \
  FAKE_TAG_NAMES="v0.2.0 v0.3.0" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a Cargo version below the newest tag makes no tag"
check "a rerun of an older release stays released" \
  'released: v0.1.6 (tagged earlier at this merge commit)' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$OLD_WS_CARGO" FAKE_TAG=here \
  FAKE_TAG_NAMES="v0.1.6 v0.3.0" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
check "a merge that removes the last note says nothing waits" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_OLD" \
  FAKE_BASE_LOG="$LOG_UNRELEASED" FAKE_TAG_NAMES= FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$REF_WF"
lacks "and never that notes wait" 'release notes wait'
check "a rerun after the release releases nothing twice" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_UNRELEASED" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_HEAD_LOG="$LOG_SHIPPED" FAKE_TAG_NAMES="v0.1.6 v0.1.7" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a rerun after the release opens no pull request"
check "notes that the parent already had make no release due" \
  'skipped: version 0.1.6 not bumped' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_UNRELEASED" \
  FAKE_BASE_LOG="$LOG_UNRELEASED" FAKE_TAG_NAMES=v0.1.6 FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$REF_WF"
check "a rust install that leaves no crate version fails" \
  'installed none not 0.1.6; install it by hand: cargo install --git https://github.com/o/r --tag v0.1.6 --locked r' \
  1 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_CARGO_INSTALL=stale
check "a rust install that leaves the version is retried and released" \
  'released: v0.1.6' 0 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_CARGO_INSTALL=stale_once
installs "a rust retry runs cargo twice" 2
logged "a rust retry forces the install" \
  'cargo install --force --git https://github.com/o/r --tag v0.1.6 --locked r'

# A CHANGELOG version is released only when newer than the PR base and the tags.
check "a changelog backfill below the base heading is skipped" \
  'skipped: changelog version 0.1.5 not newer than 0.1.6' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_BACKFILL" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a changelog backfill makes no tag and no install"
check "a renamed old heading is skipped" \
  'skipped: changelog version 0.1.5 not newer than 0.1.6' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_RENAMED" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a renamed old heading makes no tag and no install"
check "a changelog version below the newest v tag is skipped" \
  'skipped: changelog version 0.2.0 not newer than 0.3.0' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES="v0.3.0 v0.2.0 v0.1.0" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
no_write "a version below the newest v tag makes no tag and no install"
check "the CHANGELOG is compared with the PR base, not the parent" \
  'released: v0.2.0 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_NEW" \
  FAKE_BASE_SHA=2222222222222222222222222222222222222222 FAKE_BASE_LOG="$LOG_OLD" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
check "several new headings tag the highest and note the rest" \
  'note: ignored new headings: 0.2.0' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" FAKE_LOG="$LOG_MULTI" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$REF_WF"
logged "several new headings tag the highest only" \
  "-f ref=refs/tags/v0.3.0 -f sha=$SHA"
check "a tag-only release whose workflow ignores the tag is skipped" \
  'skipped: release workflow does not take the version from the tag' 0 "$PR" \
  FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO="$SAME_WS_CARGO" \
  FAKE_LOG="$LOG_NEW" FAKE_BASE_LOG="$LOG_OLD" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a tag-only release without the tag in the workflow makes no tag"

# on.push.tags only: other tags keys, negations and vendor-like names never count.
check "a docker with: tags key is not a release" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$DOCKER_WF"
check "vendor-* and verified-* tags are not releases" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$VENDOR_WF"
check "a negated !v1.* tag is not a release" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$BANG_WF"
check "a v1.* list tag is a release" 'released: v0.1.6' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$V1_WF"
check "an API error on the parent Cargo.toml fails" 'failed: read base Cargo.toml' 1 \
  "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_BASE_CARGO=error \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a failed parent read makes no tag and no install"
check "a v* tag only in a workflow comment is not a release" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$COMMENT_WF"
check "a v* list item under branches is not a release" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$BRANCH_LIST_WF"
check "a rust repo with no workflows is skipped" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO"
no_write "a rust repo with no workflows makes no tag and no install"
check "a rust repo whose workflow has no v* tag is skipped" \
  'skipped: no workflow releases on v* tags' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$NO_TAG_WF"
no_write "a rust repo with no v* tag workflow makes no tag and no install"
check "no package.json and no Cargo.toml is neither release" \
  'skipped: not a rein program or a rust release' 0 "$PR" FAKE_PKG=missing
no_write "a repo with no release files makes no tag and no install"
check "an API error on Cargo.toml fails" 'failed: read Cargo.toml' 1 "$PR" \
  FAKE_PKG=missing FAKE_CARGO=error
no_write "a failed Cargo.toml read makes no tag and no install"
check "a Cargo.toml with no version fails" 'failed: no version in Cargo.toml' 1 \
  "$PR" FAKE_PKG=missing FAKE_CARGO="$NO_VER_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a Cargo.toml with no version makes no tag and no install"
check "an existing rust tag is skipped and never moved" \
  'skipped: tag v0.1.6 exists' 0 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" \
  FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_TAG=exists
no_write "an existing rust tag makes no tag write and no install"
check "a failed cargo install names the command for a hand install" \
  'install it by hand: cargo install --git https://github.com/o/r --tag v0.1.6 --locked r' \
  1 "$PR" FAKE_PKG=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF" FAKE_CARGO_INSTALL=fail

check "a workplace rust repo with a member role is skipped" \
  'skipped: not an own repo (o)' 0 "$PR" FAKE_PKG=missing FAKE_LOGIN=me \
  FAKE_ROLE=member FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a workplace rust repo with a member role makes no tag and no install"
check "a rust repo with no org membership is skipped" \
  'skipped: not an own repo (o)' 0 "$PR" FAKE_PKG=missing FAKE_LOGIN=me \
  FAKE_ROLE=missing FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_WF"
no_write "a rust repo with no org membership makes no tag and no install"
check "a workplace rust repo with an admin role is released" \
  'released: v0.1.6' 0 "$PR" FAKE_PKG=missing FAKE_LOGIN=me FAKE_ROLE=admin \
  FAKE_CARGO="$WS_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF"

check "a virtual workspace whose members share a version is tag-only released" \
  'released: v0.2.1 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$VIRTUAL_CARGO" FAKE_BASE_CARGO="$VIRTUAL_CARGO" FAKE_LOG="$LOG_021" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES=v0.2.0 FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_VER_WF" FAKE_MEMBER_DIR="$tmp/poly-ok"
logged "the virtual workspace tag is v0.2.1 on the merge commit" \
  "-f ref=refs/tags/v0.2.1 -f sha=$SHA"
if grep -q '^cargo ' "$tmp/log"; then
  echo "FAIL a tag-only virtual workspace release made a cargo call"; fail=1
else
  echo "ok   a tag-only virtual workspace release makes no cargo call"
fi
check "a virtual workspace glob member is read for its version" \
  'released: v0.2.1 (tag only, release.yml publishes)' 0 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$GLOB_CARGO" FAKE_BASE_CARGO="$GLOB_CARGO" FAKE_LOG="$LOG_021" \
  FAKE_BASE_LOG="$LOG_OLD" FAKE_TAG_NAMES=v0.2.0 FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_VER_WF" FAKE_MEMBER_DIR="$tmp/poly-glob"
check "virtual workspace members that differ fail with their versions" \
  'failed: workspace member versions differ: polyhook-core=0.1.0, polyhook-sdk=0.2.0' 1 \
  "$PR" FAKE_PKG=missing FAKE_CARGO="$VIRTUAL_CARGO" FAKE_WORKFLOWS=$WF \
  FAKE_WORKFLOW_BODY="$TAG_VER_WF" FAKE_MEMBER_DIR="$tmp/poly-differ"
no_write "virtual workspace members that differ make no tag and no install"
check "a virtual workspace with no member versions fails" \
  'failed: no version in Cargo.toml' 1 "$PR" FAKE_PKG=missing \
  FAKE_CARGO="$VIRTUAL_CARGO" FAKE_WORKFLOWS=$WF FAKE_WORKFLOW_BODY="$TAG_WF" \
  FAKE_MEMBER_DIR="$tmp/poly-none"
no_write "a virtual workspace with no member versions makes no tag and no install"

# A rein release with a broken caller prints its caller line before released:.
mkdir -p "$tmp/callers/caller"
printf '%s\n' '{"name":"caller","repository":"github:o/caller"}' >"$tmp/callers/caller/package.json"
printf 'use run from "p"\n' >"$tmp/callers/caller/main.rein"
programs="$tmp/callers" check "a rein release prints the broken caller line" \
  'caller broken: caller https://github.com/o/caller/issues/3' 0 "$PR" FAKE_CHECK=error
programs=
last_is "the released line stays last after the caller lines" "released: v0.15.0"

# The installed callers are checked on the new version before the tag is made.
programs="$tmp/callers" check "a caller that fails the candidate check blocks the tag" \
  'caller broken: caller error: missing argument' 1 "$PR" FAKE_CANDIDATE_CHECK=error
programs="$tmp/callers" check "a blocked tag says the tag is not made" \
  'the tag is not made' 1 "$PR" FAKE_CANDIDATE_CHECK=error
last_is "the blocked line stays the last line" \
  'failed: tag blocked: p 0.15.0 breaks 1 caller(s); the tag is not made'
no_write "a caller that fails the candidate check makes no tag and no install"
programs="$tmp/callers" check "a caller that passes the candidate check lets the release proceed" \
  'released: v0.15.0' 0 "$PR"
logged "a caller that passes the candidate check gets its tag" \
  "-f ref=refs/tags/v0.15.0 -f sha=$SHA"
# A tag a workflow made first does not skip the caller check or fail the release.
programs="$tmp/callers" check "a caller broken by an already tagged release blocks the install" \
  'it is not installed' 1 "$PR" FAKE_TAG=here FAKE_CANDIDATE_CHECK=error
installs "a blocked already tagged release runs no install" 0
programs="$tmp/callers" check "a tag made during the caller check still releases" \
  'released: v0.15.0' 0 "$PR" FAKE_CREATE=raced
programs=
check "a failure after the tag says that the tag exists" \
  'The merge stands, and the tag v0.15.0 exists. Run pr-merge again' 1 "$PR" \
  FAKE_TAG=here FAKE_CLONE=fail
check "a failed candidate clone blocks the tag" 'failed: clone o/r for the candidate' 1 \
  "$PR" FAKE_CLONE=fail
no_write "a failed candidate clone makes no tag and no install"
check "a rein release with no installed callers is released" 'released: v0.15.0' 0 "$PR"

# A caller that imports a peer program resolves it only through the programs manifest.
mkdir -p "$tmp/peer/node_modules/caller" "$tmp/peer/node_modules/q"
printf '%s\n' '{"dependencies":{"p":"x","q":"x"}}' >"$tmp/peer/package.json"
printf 'lockfileVersion: 9\n' >"$tmp/peer/pnpm-lock.yaml"
printf '%s\n' '{"name":"caller","repository":"github:o/caller"}' >"$tmp/peer/node_modules/caller/package.json"
printf 'use run from "p"\nuse x from "q"\n' >"$tmp/peer/node_modules/caller/main.rein"
printf '%s\n' '{"name":"q","repository":"github:o/q"}' >"$tmp/peer/node_modules/q/package.json"
programs="$tmp/peer/node_modules" check "a caller that resolves a peer program is released" \
  'released: v0.15.0' 0 "$PR" FAKE_PEER=manifest
lacks "a caller that resolves a peer program prints no broken line" 'caller broken'
logged "a caller that resolves a peer program gets its tag" "-f ref=refs/tags/v0.15.0 -f sha=$SHA"
programs=

# A missing or failing check-callers.sh fails the release: no released line.
for variant in missing failing; do
  mkdir -p "$tmp/empty"
  rm -rf "$tmp/$variant"
  mkdir -p "$tmp/$variant"
  cp -r scripts "$tmp/$variant/scripts"
  if [ "$variant" = missing ]; then
    rm -f "$tmp/$variant/scripts/check-callers.sh"
  else
    printf '#!/bin/sh\nexit 1\n' >"$tmp/$variant/scripts/check-callers.sh"
  fi
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_SHA="$SHA" FAKE_PKG="$REIN_PKG" FAKE_TAG=absent FAKE_CREATE=ok \
    FAKE_BASE_PKG="$OLD_REIN_PKG" FAKE_START_PKG="$OLD_REIN_PKG" \
    FAKE_BASE=main FAKE_DEFAULT=main \
    FAKE_CARGO=missing FAKE_BASE_CARGO=missing FAKE_WORKFLOWS=missing FAKE_WORKFLOW_BODY= \
    FAKE_LOG=missing FAKE_BASE_LOG=missing FAKE_TAG_NAMES= FAKE_CI_BODY= \
    FAKE_BASE_SHA=1111111111111111111111111111111111111111 \
    FAKE_LOGIN=o FAKE_ROLE=missing FAKE_CARGO_INSTALL=ok FAKE_INSTALLED= \
    FAKE_INSTALL=ok FAKE_MEMBER_DIR="$tmp/none" \
    REIN_PROGRAMS_DIR="$tmp/empty" REIN_PR_MERGE_DIR="$tmp/$variant" \
    bash "$tmp/$variant/scripts/release-rein-program.sh" "$PR" 2>&1) &&
    code=0 || code=$?
  case $out in
    *"failed: check-callers.sh"*) ;;
    *) echo "FAIL $variant check-callers: no failed line: $out"; fail=1 ;;
  esac
  case $out in
    *"released: "*) echo "FAIL $variant check-callers: a released line was printed"; fail=1 ;;
  esac
  [ "$code" = 1 ] || { echo "FAIL $variant check-callers: want exit 1, got $code"; fail=1; }
done

# The install swaps the program dir: the dir the script ran from is removed, and
# the installed dir holds a check-callers.sh that passes.
rm -rf "$tmp/swap"
mkdir -p "$tmp/swap/from" "$tmp/swap/pm/scripts"
cp -r scripts "$tmp/swap/from/scripts"
printf '#!/bin/sh\nexit 0\n' >"$tmp/swap/pm/scripts/check-callers.sh"
chmod +x "$tmp/swap/pm/scripts/check-callers.sh"
rel="$tmp/swap/from/scripts/release-rein-program.sh" check \
  "a swapped program dir is released from the installed check-callers.sh" \
  'released: v0.15.0' 0 "$PR" FAKE_SWAP="$tmp/swap/from" REIN_PR_MERGE_DIR="$tmp/swap/pm"
rel=
lacks "a swapped program dir prints no missing line" 'check-callers.sh is missing'

# The installed dir has no check-callers.sh: the release fails, no released line.
mkdir -p "$tmp/nocall/pm/scripts"
check "an installed dir with no check-callers.sh fails as missing" \
  'failed: check-callers.sh is missing at' 1 "$PR" REIN_PR_MERGE_DIR="$tmp/nocall/pm"
lacks "a missing installed check-callers.sh prints no released line" 'released: '

scripts/test-release-due.sh || fail=1

if [ "$fail" = 0 ]; then
  echo "all release checks passed"
else
  echo "release checks failed"
fi
exit "$fail"
