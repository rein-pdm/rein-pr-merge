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
  *" --jq .merged")
    [ "$FAKE_MERGED" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "$FAKE_MERGED" ;;
  *" --jq .merge_commit_sha") echo "$FAKE_SHA" ;;
  *" --jq .base.ref") echo "$FAKE_BASE" ;;
  *" --jq .default_branch") echo "$FAKE_DEFAULT" ;;
  *"/commits/"*" --jq .parents[0].sha") echo 1111111111111111111111111111111111111111 ;;
  *"/contents/Cargo.toml?ref=1111111111111111111111111111111111111111"*)
    [ "$FAKE_BASE_CARGO" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_BASE_CARGO" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_BASE_CARGO" | base64 ;;
  *"user --jq .login"*) echo "$FAKE_LOGIN" ;;
  *"user/memberships/orgs/"*)
    [ "$FAKE_ROLE" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "$FAKE_ROLE" ;;
  *"/contents/package.json?"*)
    [ "$FAKE_PKG" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_PKG" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_PKG" | base64 ;;
  *"/contents/Cargo.toml?"*)
    [ "$FAKE_CARGO" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$FAKE_CARGO" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    printf '%s' "$FAKE_CARGO" | base64 ;;
  *"/contents/.github/workflows/"*)
    printf '%s' "$FAKE_WORKFLOW_BODY" | base64 ;;
  *"/contents/.github/workflows?"*)
    [ "$FAKE_WORKFLOWS" = missing ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s\n' "$FAKE_WORKFLOWS" ;;
  *"/git/ref/tags/"*)
    [ "$FAKE_TAG" = exists ] && { echo '{}'; exit 0; }
    [ "$FAKE_TAG" = error ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"/git/refs "*)
    [ "$FAKE_CREATE" = fail ] && { echo "gh: Reference already exists (HTTP 422)" >&2; exit 1; }
    echo '{}' ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
cat >"$tmp/bin/rein" <<'STUB'
#!/bin/sh
echo "rein $*" >>"$LOG"
[ "$FAKE_INSTALL" = fail ] && { echo "rein: install failed" >&2; exit 1; }
[ "$FAKE_INSTALL" = warn ] && { echo "error-ex: harmless, exit 0"; exit 0; }
echo "installed"
STUB
cat >"$tmp/bin/cargo" <<'STUB'
#!/bin/sh
echo "cargo $*" >>"$LOG"
[ "$FAKE_CARGO_INSTALL" = fail ] && { echo "cargo: install failed" >&2; exit 1; }
echo "installed"
STUB
chmod +x "$tmp/bin/gh" "$tmp/bin/rein" "$tmp/bin/cargo"

PR=https://github.com/o/r/pull/7
SHA=0123456789abcdef0123456789abcdef01234567
REIN_PKG='{"name":"p","version":"0.15.0","engines":{"rein":"^0.1.2"},"files":["**/*.rein"]}'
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
WF=.github/workflows/release.yml

# check <name> <text the output must hold> <exit code> <url> [VAR=value ...]
check() {
  name=$1 want=$2 want_code=$3 url=$4
  shift 4
  : >"$tmp/log"
  out=$(env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_MERGED=true \
    FAKE_SHA="$SHA" FAKE_PKG="$REIN_PKG" FAKE_TAG=absent FAKE_CREATE=ok \
    FAKE_BASE=main FAKE_DEFAULT=main \
    FAKE_CARGO=missing FAKE_BASE_CARGO=missing FAKE_WORKFLOWS=missing FAKE_WORKFLOW_BODY= \
    FAKE_LOGIN=o FAKE_ROLE=missing \
    FAKE_CARGO_INSTALL=ok \
    FAKE_INSTALL=ok "$@" bash scripts/release-rein-program.sh "$url" 2>&1)
  code=$?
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

check "no URL prints usage and exits 2" 'usage: release-rein-program.sh' 2 ""
check "a non-PR URL prints usage and exits 2" 'usage: release-rein-program.sh' 2 \
  "https://example.com/x"
check "a PR that is not merged is skipped" 'skipped: not merged' 0 "$PR" \
  FAKE_MERGED=false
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
check "an API error on the tag read fails" 'failed: read tag v0.15.0' 1 "$PR" \
  FAKE_TAG=error
no_write "a failed tag read makes no tag write and no install"
check "a released program is tagged then installed" 'released: v0.15.0' 0 "$PR"
logged "the tag is made on the merge commit" \
  "-f ref=refs/tags/v0.15.0 -f sha=$SHA"
logged "the release installs by its git tag" \
  'rein install -g github:o/r#v0.15.0'
check "a failed tag create fails and installs nothing" 'failed: create tag v0.15.0' 1 \
  "$PR" FAKE_CREATE=fail
if grep -q '^rein ' "$tmp/log"; then
  echo "FAIL a failed tag create makes no install"; fail=1
else
  echo "ok   a failed tag create makes no install"
fi
check "a failed install fails and names the tag for a hand install" \
  'install it by hand: rein install -g github:o/r#v0.15.0' 1 "$PR" FAKE_INSTALL=fail
check "an install that exits 0 and prints error-ex is released" \
  'released: v0.15.0' 0 "$PR" FAKE_INSTALL=warn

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
no_write "a rust version not bumped makes no tag and no install"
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

if [ "$fail" = 0 ]; then
  echo "all release checks passed"
else
  echo "release checks failed"
fi
exit "$fail"
