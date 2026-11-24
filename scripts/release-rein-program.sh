#!/usr/bin/env bash
# Tag a merged PR's merge commit as v<version> and install that release, when
# the repo at that commit is a Rein program or a Rust repo whose workflow
# publishes on v* tags. Never moves a tag.
# Usage: release-rein-program.sh <pr-url>
# Prints one line per step, then one result line. The first word of the result
# is released, skipped or failed:
#   skipped: not merged | not a rein program or a rust release |
#     no workflow releases on v* tags | not an own repo (<owner>) |
#     version <version> not bumped | tag v<version> exists
#   released: v<version>
#   failed: <reason>            (exit 1; the caller never retries)
# A Rein program has a rein engine or a .rein entry in files in package.json.
# A Rust release has a version in Cargo.toml ([workspace.package], else
# [package]) and a workflow with a tags: v* trigger; it installs with cargo.
# A Rust repo releases only when the account owns it or is an admin of its org.
# Needs node, which rein itself needs, to read package.json and Cargo.toml.
set -euo pipefail

errs="$(mktemp)"
trap 'rm -f "$errs"' EXIT
trap 'echo "failed: error at line $LINENO"; exit 1' ERR

# Reads a workflow on stdin; true when a tags: list under it holds v*.
# Comments are stripped first. Quotes are not matched, so the awk runs bare.
on_v_tag() {
  awk '
    { line = $0; sub(/#.*$/, "", line) }
    line ~ /^[ \t]*tags:/ {
      if (line ~ /(^|[^a-zA-Z0-9])v[*]/) found = 1
      tags = 1; indent = match(line, /[^ ]/); next
    }
    tags && line ~ /^[ \t]*-[ \t]*[^a-zA-Z0-9 \t]?v[*]/ { found = 1 }
    tags && line ~ /^[ \t]*[^ \t-]/ && match(line, /[^ ]/) <= indent { tags = 0 }
    END { exit !found }
  '
}

# Reads a Cargo.toml on stdin; prints the [package] name, or nothing.
crate_name() {
  node -e '
    const lines = require("fs").readFileSync(0, "utf8").split("\n");
    let sec = "";
    for (const raw of lines) {
      const line = raw.replace(/#.*$/, "").trim();
      const h = line.match(/^\[(.+)\]$/);
      if (h) { sec = h[1].trim(); continue; }
      const m = line.match(/^name\s*=\s*"([^"]*)"/);
      if (m && sec === "package") { console.log(m[1]); break; }
    }
  '
}

# Reads a Cargo.toml on stdin; prints its [workspace.package] or [package] version.
cargo_version() {
  node -e '
    const lines = require("fs").readFileSync(0, "utf8").split("\n");
    let sec = "", ws = "", pk = "";
    for (const raw of lines) {
      const line = raw.replace(/#.*$/, "").trim();
      const h = line.match(/^\[(.+)\]$/);
      if (h) { sec = h[1].trim(); continue; }
      const m = line.match(/^version\s*=\s*"([^"]*)"/);
      if (m && sec === "workspace.package" && !ws) ws = m[1];
      if (m && sec === "package" && !pk) pk = m[1];
    }
    console.log(ws || pk);
  '
}

if [[ ! "${1:-}" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$ ]]; then
  echo "usage: release-rein-program.sh <pr-url>" >&2
  exit 2
fi
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
name="${BASH_REMATCH[2]}"
number="${BASH_REMATCH[3]}"

merged="$(gh api "repos/$repo/pulls/$number" --jq .merged)"
if [[ "$merged" != true ]]; then
  echo "skipped: not merged"
  exit 0
fi

# Only a PR merged into the default branch releases: a stacked PR merged into
# its parent must never get the tag.
base="$(gh api "repos/$repo/pulls/$number" --jq .base.ref)"
default="$(gh api "repos/$repo" --jq .default_branch)"
if [[ "$base" != "$default" ]]; then
  echo "skipped: not merged into $default"
  exit 0
fi

sha="$(gh api "repos/$repo/pulls/$number" --jq .merge_commit_sha)"
if [[ -z "$sha" || "$sha" == null ]]; then
  echo "failed: no merge commit"
  exit 1
fi

# kind is rein, or rust when set below. A repo with no package.json at the
# merge commit, or a package.json that is not a Rein program, may be a Rust one.
kind=""
if content="$(gh api "repos/$repo/contents/package.json?ref=$sha" \
  --jq .content 2>"$errs")"; then
  pkg="$(printf '%s' "$content" | base64 -d)"
  facts="$(node -e '
    const p = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const files = Array.isArray(p.files) ? p.files : [];
    const rein = Boolean(p.engines && p.engines.rein) ||
      files.some((f) => String(f).endsWith(".rein"));
    console.log(rein ? "rein" : "other");
    console.log(p.version || "");
  ' <<<"$pkg")"
  if [[ "$(sed -n 1p <<<"$facts")" == rein ]]; then
    kind=rein
    version="$(sed -n 2p <<<"$facts")"
    if [[ -z "$version" ]]; then
      echo "failed: no version in package.json"
      exit 1
    fi
  fi
elif ! grep -q 'HTTP 404' "$errs"; then
  echo "failed: read package.json: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

if [[ -z "$kind" ]]; then
  if ! cargo_b64="$(gh api "repos/$repo/contents/Cargo.toml?ref=$sha" \
    --jq .content 2>"$errs")"; then
    if grep -q 'HTTP 404' "$errs"; then
      echo "skipped: not a rein program or a rust release"
      exit 0
    fi
    echo "failed: read Cargo.toml: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  cargo_toml="$(printf '%s' "$cargo_b64" | base64 -d)"

  # A Rust repo releases only when a workflow runs on a v* tag push.
  workflows=""
  if ! workflows="$(gh api "repos/$repo/contents/.github/workflows?ref=$sha" \
    --jq '.[].path' 2>"$errs")"; then
    if ! grep -q 'HTTP 404' "$errs"; then
      echo "failed: read workflows: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi
    workflows=""
  fi
  releases=no
  while IFS= read -r wf; do
    [[ -n "$wf" ]] || continue
    if ! wf_b64="$(gh api "repos/$repo/contents/$wf?ref=$sha" --jq .content \
      2>"$errs")"; then
      echo "failed: read $wf: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi
    wf_text="$(printf '%s' "$wf_b64" | base64 -d)"
    if on_v_tag <<<"$wf_text"; then
      releases=yes
      break
    fi
  done <<<"$workflows"
  if [[ "$releases" != yes ]]; then
    echo "skipped: no workflow releases on v* tags"
    exit 0
  fi

  # A workplace repo is never tagged: only an owned repo or an org admin.
  owner="${repo%%/*}"
  if ! login="$(gh api user --jq .login 2>"$errs")"; then
    echo "failed: read login: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if [[ "$owner" != "$login" ]]; then
    if ! role="$(gh api "user/memberships/orgs/$owner" --jq .role \
      2>"$errs")"; then
      if ! grep -Eq 'HTTP (403|404)' "$errs"; then
        echo "failed: read org role: $(tr '\n' ' ' <"$errs")"
        exit 1
      fi
      role=none
    fi
    if [[ "$role" != admin ]]; then
      echo "skipped: not an own repo ($owner)"
      exit 0
    fi
  fi

  kind=rust
  version="$(cargo_version <<<"$cargo_toml")"
  if [[ -z "$version" ]]; then
    echo "failed: no version in Cargo.toml"
    exit 1
  fi
  # shortcut: a workspace with no [package] name installs the repo name, the
  # old rule; upgrade to read the crate from the workspace members.
  crate="$(crate_name <<<"$cargo_toml")"
  crate="${crate:-$name}"

  # A feature PR must bump the version: the parent of the merge commit
  # must not already carry it. No Cargo.toml there means a new crate.
  parent="$(gh api "repos/$repo/commits/$sha" --jq .parents[0].sha)"
  if old_b64="$(gh api "repos/$repo/contents/Cargo.toml?ref=$parent" \
    --jq .content 2>"$errs")"; then
    old_version="$(printf '%s' "$old_b64" | base64 -d | cargo_version)"
  elif grep -q 'HTTP 404' "$errs"; then
    old_version=""
  else
    echo "failed: read base Cargo.toml: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if [[ "$old_version" == "$version" ]]; then
    echo "skipped: version $version not bumped"
    exit 0
  fi
fi
tag="v$version"

if [[ "$kind" == rein ]]; then
  install=(rein install -g "github:$repo#$tag")
else
  install=(cargo install --git "https://github.com/$repo" --tag "$tag" \
    --locked "$crate")
fi

# A 404 means the tag is free; any other error stops the release.
if gh api "repos/$repo/git/ref/tags/$tag" >/dev/null 2>"$errs"; then
  echo "skipped: tag $tag exists"
  exit 0
fi
if ! grep -q 'HTTP 404' "$errs"; then
  echo "failed: read tag $tag: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

if ! gh api "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$sha" \
  >/dev/null 2>"$errs"; then
  echo "failed: create tag $tag: $(tr '\n' ' ' <"$errs")"
  exit 1
fi
echo "tagged: $tag on $sha"

# The install exit code decides. A failed install leaves the tag in place.
if ! "${install[@]}" >/dev/null 2>&1; then
  echo "failed: tag $tag created; install it by hand: ${install[*]}"
  exit 1
fi
echo "installed: $tag"
echo "released: $tag"
