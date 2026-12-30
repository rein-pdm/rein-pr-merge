#!/usr/bin/env bash
# Tag a merged PR's merge commit as v<version> and install that release, when
# the repo at that commit is a Rein program or a Rust repo whose workflow
# publishes on v tags. Never moves a tag.
# Usage: release-rein-program.sh <pr-url>
# Prints one line per step, then one result line. The first word of the result
# is released, due, deferred, skipped or failed:
#   deferred: part N of M, not the last part (the last part releases the stack)
#   due: <url>: the merge added notes under ## [Unreleased] of CHANGELOG.md and
#     no version, so release-due.sh opened the release PR at that link.
#   skipped: not merged | not merged into <default> |
#     not a rein program or a rust release | no workflow releases on v* tags |
#     release notes wait, but the repo has no plain vX.Y.Z tag |
#     not an own repo (<owner>) | version <version> not bumped; next version is <N> |
#     changelog version <X.Y.Z> not newer than <highest> |
#     changelog version <X.Y.Z> below cargo version <V> |
#     version <version> is below the newest tag <tag> |
#     first release needs a tag or a CHANGELOG heading to compare with |
#     release workflow does not take the version from the tag |
#     v<version> already tagged at <short sha> | tag v<version> exists
#   released: v<version>
#   released: v<version> (tag only, release.yml publishes)
#   released: v<version> (tagged earlier at this merge commit)
#   released: v<version> (tag only, release.yml publishes; tagged earlier at this merge commit)
#   failed: <reason>            (exit 1; the caller never retries)
# A tag already at this merge commit is this release: it is installed when the
# installed version is missing or older, and the result says it was tagged earlier.
# Step lines before the result: tagged: v<version> on <sha>, and
# note: ignored new headings: <X.Y.Z, ...> when a merge adds several headings.
# When a merge leaves the version unchanged and its tag exists, a line
# warning: merged change is unreleased; version <version> not bumped comes
# before the skipped result, which stays the last line.
# A Rein program has a rein engine or a .rein entry in files in package.json.
# A Rust release has a version in Cargo.toml ([workspace.package], else
# [package], else the one version of its [workspace] members) and a workflow
# with a tags: v trigger; it installs with cargo.
# When the merge leaves that version unchanged and adds a CHANGELOG.md heading
# ## [X.Y.Z], the highest such heading is the version and only the tag is made.
# That heading must be higher than every heading of the PR base and than the
# newest v tag, and the release workflow must read the version from the tag.
# A Rust repo releases only when the account owns it or is an admin of its org.
# Needs node, which rein itself needs, to read package.json and Cargo.toml.
# A Rein program's installed callers must pass rein check on the new version
# before the tag is made; a failing caller fails the release (failed: tag blocked).
# The same check runs before an install when the tag is already at this merge
# commit (made by a tag workflow or an earlier run).
set -euo pipefail

errs="$(mktemp)"
cand=""
trap 'rm -f "$errs"; [[ -z "$cand" ]] || rm -rf "$cand"' EXIT
run_code="${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}"
# What stands at a failure. It changes when the release tag is there.
stands="The merge stands, and no release was made."
# The one text of every failure: failed <what: cause> [<next step>].
failed() {
  echo "failed: ${1% }. $stands" \
    "${2:-Run pr-merge again on the merged pull request.} Run code: $run_code"
}
trap 'failed "error at line $LINENO"; exit 1' ERR

# Reads a workflow on stdin; true when on.push.tags lists a v release tag: v*,
# or v then a digit, [ or * (v[0-9]+.[0-9]+.[0-9]+, v1.*). Other keys named
# tags (docker with: tags:) and ! negations never count. Indentation tells the
# nesting; quotes are stripped from each value.
# Not parsed, so they fail safe (no release): flow style (on: {push: ...}), a
# quoted "on": key, and CRLF line endings. The last one is refused outright.
on_v_tag() {
  awk -v sq="'" '
    BEGIN { on_ind = -1; push_ind = -1; tags = 0 }
    function ind_of(s) { return match(s, /[^ ]/) - 1 }
    function check(v) {
      gsub(/^[ \t]+|[ \t]+$/, "", v); gsub(/"/, "", v); gsub(sq, "", v)
      if (v ~ /^v[0-9*[]/) found = 1
    }
    index($0, "\r") { crlf = 1 }
    { line = $0; sub(/(^|[ \t])#.*$/, "", line) }
    line ~ /^[ \t]*$/ { next }
    line ~ /^[ \t]*-/ {
      if (tags && ind_of(line) >= tags_ind) { item = line; sub(/^[ \t]*-/, "", item); check(item) }
      next
    }
    {
      ind = ind_of(line)
      if (on_ind >= 0 && ind <= on_ind && line !~ /^[ \t]*on:/) on_ind = -1
      if (push_ind >= 0 && ind <= push_ind && line !~ /^[ \t]*push:/) push_ind = -1
      if (tags && ind <= tags_ind) tags = 0
      if (line ~ /^[ \t]*on:/) { on_ind = ind; push_ind = -1; next }
      if (on_ind >= 0 && line ~ /^[ \t]*push:/ && ind > on_ind) { push_ind = ind; next }
      if (push_ind >= 0 && line ~ /^[ \t]*tags:/ && ind > push_ind) {
        tags_ind = ind; val = line; sub(/^[ \t]*tags:[ \t]*/, "", val)
        if (val ~ /^\[/) {
          sub(/^\[/, "", val); sub(/\].*$/, "", val)
          n = split(val, items, ","); for (i = 1; i <= n; i++) check(items[i])
        } else if (val != "") check(val)
        else tags = 1
        next
      }
    }
    END { exit !(found && !crlf) }
  '
}

# Reads a workflow on stdin; true when a value derives the version from the
# tag: GITHUB_REF_NAME, github.ref_name or refs/tags/. Comments are stripped
# first. A concurrency group, an if: condition and GITHUB_REF_TYPE never count,
# so a workflow that only groups runs by ref does not pass.
takes_version_from_tag() {
  awk '
    { line = $0; sub(/(^|[ \t])#.*$/, "", line) }
    line ~ /^[ \t-]*(group|if|concurrency):/ { next }
    line ~ /GITHUB_REF_NAME|github\.ref_name|refs\/tags\// { found = 1 }
    END { exit !found }
  '
}

# Reads CHANGELOG.md text on stdin; prints its X.Y.Z headings, top first.
changelog_versions() {
  sed -n 's/^## \[\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)\].*$/\1/p'
}

# Reads version lines on stdin; prints the highest, or nothing. sort -V puts ~
# before the end of a line, so 0.2.0-rc.1 ranks below 0.2.0, as in semver.
# Build metadata (+x) has no rank there, so it goes.
highest() {
  sed '/^$/d; s/+.*//; s/-/~/' | sort -V | tail -1 | sed 's/~/-/'
}

# True when version $1 is higher than $2, or $2 is empty.
is_newer() {
  [[ -z "$2" ]] && return 0
  local a="${1%%+*}" b="${2%%+*}"
  [[ "$a" != "$b" && "$(printf '%s\n%s\n' "$a" "$b" | highest)" == "$a" ]]
}

# Sets log_text to CHANGELOG.md at a ref; empty when the file is absent.
read_changelog() {
  local b64
  if b64="$(gh api "repos/$repo/contents/CHANGELOG.md?ref=$1" --jq .content \
    2>"$errs")"; then
    log_text="$(printf '%s' "$b64" | base64 -d)"
  elif grep -q 'HTTP 404' "$errs"; then
    log_text=""
  else
    failed "read CHANGELOG.md: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
}

# Sets tag_max to the highest vX.Y.Z tag of the repo, or to nothing.
read_tag_max() {
  if ! tag_names="$(gh api "repos/$repo/tags" --paginate --jq '.[].name' \
    2>"$errs")"; then
    failed "read tags: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  tag_max="$(sed -n 's/^v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$/\1/p' \
    <<<"$tag_names" | highest)"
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

# Reads a root Cargo.toml on stdin; prints its [workspace] members, one per line.
workspace_members() {
  node -e '
    const text = require("fs").readFileSync(0, "utf8")
      .split("\n").map((l) => l.replace(/#.*$/, "")).join("\n");
    const ws = text.match(/^\[workspace\]([\s\S]*?)(?=^\[|(?![\s\S]))/m);
    const m = ws && ws[1].match(/members\s*=\s*\[([^\]]*)\]/);
    if (m) for (const s of m[1].matchAll(/"([^"]*)"/g)) console.log(s[1]);
  '
}

# Sets member_list to "<crate>=<version>" lines for the workspace members at
# ref $1, given the root Cargo.toml text as $2. A member with version.workspace
# = true has no version here and is skipped, as is a missing path.
# shortcut: only a trailing dir/* glob is listed, upgrade to a full glob match.
member_versions() {
  local ref=$1 m listed path toml toml_b64 v n
  member_list=""
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    if [[ "$m" == */\* ]]; then
      local dir="${m%/\*}"
      if ! listed="$(gh api "repos/$repo/contents/$dir?ref=$ref" \
        --jq '.[] | select(.type == "dir") | .path' 2>"$errs")"; then
        if grep -q 'HTTP 404' "$errs"; then
          continue
        fi
        failed "read $dir: $(tr '\n' ' ' <"$errs")"
        exit 1
      fi
    else
      listed="$m"
    fi
    while IFS= read -r path; do
      [[ -n "$path" ]] || continue
      if ! toml_b64="$(gh api "repos/$repo/contents/$path/Cargo.toml?ref=$ref" \
        --jq .content 2>"$errs")"; then
        if grep -q 'HTTP 404' "$errs"; then
          continue
        fi
        failed "read $path/Cargo.toml: $(tr '\n' ' ' <"$errs")"
        exit 1
      fi
      toml="$(printf '%s' "$toml_b64" | base64 -d)"
      v="$(cargo_version <<<"$toml")"
      [[ -n "$v" ]] || continue
      n="$(crate_name <<<"$toml")"
      member_list+="${n:-$path}=$v"$'\n'
    done <<<"$listed"
  done <<<"$(workspace_members <<<"$2")"
}

# Sets ws_version to the version of the root Cargo.toml text $2 at ref $1. With
# no version of its own (a virtual workspace), it is the one version all the
# members share; members that differ fail the release. With differ-ok as $3 they
# give no version: that is the parent of a merge that made them equal.
workspace_version() {
  ws_version="$(cargo_version <<<"$2")"
  if [[ -n "$ws_version" ]]; then
    return 0
  fi
  member_versions "$1" "$2"
  ws_version="$(sed '/^$/d; s/^[^=]*=//' <<<"$member_list" | sort -u)"
  if [[ -n "$(sed -n 2p <<<"$ws_version")" ]]; then
    if [[ "${3:-}" == differ-ok ]]; then
      ws_version=""
      return 0
    fi
    local joined
    joined="$(sed '/^$/d' <<<"$member_list" | paste -sd, - | sed 's/,/, /g')"
    failed "workspace member versions differ: $joined" \
      "Give the members one version above the newest v tag in a pull request, with the waiting notes under its heading."
    exit 1
  fi
}

# Prints the installed version (no v) of the program or crate, or nothing.
# rein lists a scoped package by its full name or without the @scope/ part.
installed_version() {
  if [[ "$kind" == rein ]]; then
    local short="${pkg_name#@*/}"
    { rein list -l 2>/dev/null || true; } |
      awk -v n="$pkg_name" -v s="$short" \
        '$1 == "user" && ($3 == n || $3 == s) { print $2; exit }'
  else
    { cargo install --list 2>/dev/null || true; } | awk -v c="$crate" '
      /^[^ \t]/ && $1 == c { v = $2; sub(/:$/, "", v); sub(/^v/, "", v); print v; exit }'
  fi
}

# Prints the pin of the program in the programs manifest $1, or nothing.
manifest_pin() {
  node -e '
    const fs = require("fs");
    let pin = "";
    try {
      pin = (JSON.parse(fs.readFileSync(process.argv[1], "utf8")).dependencies || {})[process.argv[2]] || "";
    } catch (e) {}
    console.log(pin);
  ' "$1" "$pkg_name"
}

dir="$(cd "$(dirname "$0")" && pwd)"
if ! ref="$("$dir/pr-url.sh" "${1:-}")"; then
  echo "usage: release-rein-program.sh <pr-url | owner/repo#N>. Run code: $run_code" >&2
  exit 2
fi
[[ "$ref" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]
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

# An earlier part (N below M) answers deferred and tags nothing; only part M releases.
# Its merge commit is partial, and a tag on it would block the last part's release.
# The part's own 🤖 Split: part N of M comment gives its place.
# post-split.sh posts it with this gh login: a comment of any other account is not a mark.
if ! me="$(gh api user --jq .login 2>"$errs")"; then
  failed "read login: $(tr '\n' ' ' <"$errs")"
  exit 1
fi
if ! split="$(gh api --paginate "repos/$repo/issues/$number/comments" \
  --jq ".[] | select(.user.login == \"$me\") | .body" 2>"$errs")"; then
  failed "read comments: $(tr '\n' ' ' <"$errs")"
  exit 1
fi
place="$(sed -nE 's/^🤖 Split: part ([0-9]+) of ([0-9]+).*/\1 \2/p' \
  <<<"$split" | head -1)"
if [[ -n "$place" ]]; then
  read -r index total <<<"$place"
  if (( index < total )); then
    echo "deferred: part $index of $total, the last part releases the stack"
    exit 0
  fi
fi

# The commit before PR $1, whose merge commit is $2. A rebase merge puts every PR
# commit on the base branch, so the first parent can still be one of them.
before_pr() {
  local at=$2 parent numbers
  while :; do
    parent="$(gh api "repos/$repo/commits/$at" --jq .parents[0].sha)" || return 1
    numbers="$(gh api "repos/$repo/commits/$parent/pulls" --jq '.[].number')" || return 1
    grep -qx -- "$1" <<<"$numbers" || break
    at=$parent
  done
  echo "$parent"
}

# The last part releases what the whole stack changed: an earlier part may hold
# the version bump or the notes. So compare with the commit before part 1.
stack_base=""
first="$(sed -nE 's/^🤖 Split: part [0-9]+ of [0-9]+\. Parts in order: ([^ [:cntrl:]]+).*/\1/p' \
  <<<"$split" | head -1)"
if [[ "$first" =~ ^https://github\.com/"$repo"/pull/([0-9]+)$ ]]; then
  if ! first_sha="$(gh api "repos/$repo/pulls/${BASH_REMATCH[1]}" \
    --jq 'select(.merged).merge_commit_sha' 2>"$errs")"; then
    failed "read the first part: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if [[ -n "$first_sha" ]]; then
    stack_base="$(before_pr "${first##*/}" "$first_sha")"
  fi
fi

sha="$(gh api "repos/$repo/pulls/$number" --jq .merge_commit_sha)"
if [[ -z "$sha" || "$sha" == null ]]; then
  failed "no merge commit"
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
    console.log(p.name || "");
  ' <<<"$pkg")"
  if [[ "$(sed -n 1p <<<"$facts")" == rein ]]; then
    kind=rein
    version="$(sed -n 2p <<<"$facts")"
    pkg_name="$(sed -n 3p <<<"$facts")"
    if [[ -z "$version" ]]; then
      failed "no version in package.json" "Set one in a pull request."
      exit 1
    fi
    if [[ -z "$pkg_name" ]]; then
      failed "no name in package.json" "Set one in a pull request."
      exit 1
    fi
  fi
elif ! grep -q 'HTTP 404' "$errs"; then
  failed "read package.json: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

if [[ -z "$kind" ]]; then
  if ! cargo_b64="$(gh api "repos/$repo/contents/Cargo.toml?ref=$sha" \
    --jq .content 2>"$errs")"; then
    if grep -q 'HTTP 404' "$errs"; then
      echo "skipped: not a rein program or a rust release"
      exit 0
    fi
    failed "read Cargo.toml: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  cargo_toml="$(printf '%s' "$cargo_b64" | base64 -d)"

  # A Rust repo releases only when a workflow runs on a v tag push.
  workflows=""
  if ! workflows="$(gh api "repos/$repo/contents/.github/workflows?ref=$sha" \
    --jq '.[].path' 2>"$errs")"; then
    if ! grep -q 'HTTP 404' "$errs"; then
      failed "read workflows: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi
    workflows=""
  fi
  # Every v-tag workflow is read. The tag-only release needs one of them to
  # derive the version from the tag: that one publishes.
  releases=no
  proves=no
  while IFS= read -r wf; do
    [[ -n "$wf" ]] || continue
    if ! wf_b64="$(gh api "repos/$repo/contents/$wf?ref=$sha" --jq .content \
      2>"$errs")"; then
      failed "read $wf: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi
    wf_text="$(printf '%s' "$wf_b64" | base64 -d)"
    if on_v_tag <<<"$wf_text"; then
      releases=yes
      if takes_version_from_tag <<<"$wf_text"; then
        proves=yes
      fi
    fi
  done <<<"$workflows"
  if [[ "$releases" != yes ]]; then
    echo "skipped: no workflow releases on v* tags"
    exit 0
  fi

  # A workplace repo is never tagged: only an owned repo or an org admin.
  owner="${repo%%/*}"
  if ! login="$(gh api user --jq .login 2>"$errs")"; then
    failed "read login: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if [[ "$owner" != "$login" ]]; then
    if ! role="$(gh api "user/memberships/orgs/$owner" --jq .role \
      2>"$errs")"; then
      if ! grep -Eq 'HTTP (403|404)' "$errs"; then
        failed "read org role: $(tr '\n' ' ' <"$errs")"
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
  workspace_version "$sha" "$cargo_toml"
  version="$ws_version"
  if [[ -z "$version" ]]; then
    failed "no version in Cargo.toml" "Set one above the newest v tag in a pull request, with the waiting notes under its heading."
    exit 1
  fi
  # shortcut: a workspace with no [package] name installs the repo name, the
  # old rule; upgrade to read the crate from the workspace members.
  crate="$(crate_name <<<"$cargo_toml")"
  crate="${crate:-$name}"

  # Another release after part 1 already holds the older parts: compare from it,
  # so its heading or Cargo bump does not count as the stack's own.
  if [[ -n "$stack_base" ]]; then
    read_tag_max
    if [[ -n "$tag_max" ]]; then
      released="$(gh api "repos/$repo/commits/v$tag_max" --jq .sha)"
      since="$(gh api "repos/$repo/compare/$stack_base...$released" --jq .status)"
      after="$(gh api "repos/$repo/compare/$released...$sha" --jq .status)"
      if [[ "$since" == ahead && "$after" == ahead ]]; then
        stack_base="$released"
      fi
    fi
  fi

  # A feature PR must bump the version: the commit before the PR must not
  # already carry it. No Cargo.toml there means a new crate.
  parent="${stack_base:-$(before_pr "$number" "$sha")}"
  if old_b64="$(gh api "repos/$repo/contents/Cargo.toml?ref=$parent" \
    --jq .content 2>"$errs")"; then
    workspace_version "$parent" "$(printf '%s' "$old_b64" | base64 -d)" differ-ok
    old_version="$ws_version"
  elif grep -q 'HTTP 404' "$errs"; then
    old_version=""
  else
    failed "read base Cargo.toml: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi

  # A release.yml that sets the version from the tag keeps Cargo.toml fixed; the
  # new CHANGELOG headings name the version instead. The PR base is compared,
  # not the parent of the merge commit, so a rebase merge sees the whole PR.
  # shortcut: pulls base.sha can be older than the merge base of a squash
  # merge; the floor and the Cargo check still bound what is tagged.
  tag_only=""
  if [[ "$old_version" == "$version" ]]; then
    if ! base_sha="${stack_base:-$(gh api "repos/$repo/pulls/$number" --jq .base.sha \
      2>"$errs")}"; then
      failed "read PR base: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi
    read_changelog "$sha"
    now_log="$log_text"
    read_changelog "$base_sha"
    base_log="$log_text"
    base_versions="$(changelog_versions <<<"$base_log")"
    new_versions=""
    while IFS= read -r v; do
      [[ -n "$v" ]] || continue
      if ! grep -qxF -- "$v" <<<"$base_versions"; then
        new_versions+="$v"$'\n'
      fi
    done <<<"$(changelog_versions <<<"$now_log")"
    if [[ -z "$new_versions" ]]; then
      # New notes under ## [Unreleased], in a repo whose release workflow takes
      # the version from the tag: open the release PR.
      notes_now="$("$dir/release-due.sh" notes <<<"$now_log")"
      notes_base="$("$dir/release-due.sh" notes <<<"$base_log")"
      # The lines that this merge added, headings and blank lines left out.
      added="$(grep -vxF -f <(printf '%s\n' "$notes_base") <<<"$notes_now" |
        grep -vE '^[[:space:]]*(#+ .*)?$' || true)"
      if [[ "$proves" == yes && -n "$added" ]]; then
        # The notes of the default branch now, not of this merge: a rerun after
        # the release finds them under a version, so nothing is released twice.
        read_changelog "$default"
        read_tag_max
        # The release step takes only a version above every tag and heading, and
        # not below the Cargo version, so the count starts from all three.
        from="$(printf '%s\n%s\n' "$tag_max" "$(changelog_versions <<<"$log_text")" |
          highest)"
        due="$("$dir/release-due.sh" next "${from:-0.0.0}" <<<"$log_text")"
        if [[ -n "$due" && -z "$tag_max" ]]; then
          echo "skipped: release notes wait, but the repo has no plain vX.Y.Z tag." \
            "The first release is by hand: put the notes under a version heading" \
            "in CHANGELOG.md, then make that tag at the commit with the heading."
          exit 0
        fi
        if [[ -n "$due" ]]; then
          # Not below the Cargo version of the default branch now. A suffixed
          # one, such as 0.2.0-dev, leads to its plain version.
          if ! head_b64="$(gh api "repos/$repo/contents/Cargo.toml?ref=$default" \
            --jq .content 2>"$errs")"; then
            failed "read Cargo.toml of $default: $(tr '\n' ' ' <"$errs")"
            exit 1
          fi
          workspace_version "$default" "$(printf '%s' "$head_b64" | base64 -d)"
          due="$(printf '%s\n%s\n' "$due" "${ws_version%%[-+]*}" | highest)"
          if ! opened="$("$dir/release-due.sh" open "$ref" "v$due")"; then
            [[ -n "$opened" ]] ||
              opened="$(failed "open the release v$due: see the output above")"
            echo "$opened"
            exit 1
          fi
          echo "due: ${opened#opened: }"
          exit 0
        fi
      fi
      # A peer PR may have bumped and tagged this version first: name its tag.
      # A missing tag answers 404 or 422 (No commit found for SHA).
      if tag_sha="$(gh api "repos/$repo/commits/v$version" --jq .sha \
        2>"$errs")"; then
        result="skipped: v$version already tagged at ${tag_sha:0:7}"
      elif grep -Eq 'HTTP (404|422)' "$errs"; then
        # Only a plain X.Y.Z names a next patch; a suffixed version names none.
        if [[ "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
          next_ver="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((10#${BASH_REMATCH[3]} + 1))"
          result="skipped: version $version not bumped; next version is $next_ver"
        else
          result="skipped: version $version not bumped"
        fi
      else
        failed "read tag v$version: $(tr '\n' ' ' <"$errs")"
        exit 1
      fi
      # The warning comes before the result line, which stays the last line.
      echo "warning: merged change is unreleased; version $version not bumped"
      echo "$result"
      exit 0
    fi
    cargo_ver="$version"
    version="$(printf '%s' "$new_versions" | highest)"

    # A tag at this merge commit is an earlier run's tag-only release: the floor
    # below would skip it, since the tag is the newest v tag. A missing tag
    # answers 404 or 422, as above; any other error stops the run.
    if tag_at="$(gh api "repos/$repo/commits/v$version" --jq .sha 2>"$errs")"; then
      if [[ "$tag_at" == "$sha" ]]; then
        echo "released: v$version (tag only, release.yml publishes; tagged earlier at this merge commit)"
        exit 0
      fi
    elif ! grep -Eq 'HTTP (404|422)' "$errs"; then
      failed "read tag v$version: $(tr '\n' ' ' <"$errs")"
      exit 1
    fi

    # The floor: the highest base heading or v tag. A backfill, a renamed
    # heading or an old version is never released.
    read_tag_max
    floor="$(printf '%s\n%s\n' "$(highest <<<"$base_versions")" "$tag_max" |
      highest)"
    # With no base heading and no tag there is nothing to compare with: only
    # the heading that equals the Cargo version may release.
    if [[ -z "$floor" ]]; then
      if [[ "$version" != "$cargo_ver" ]]; then
        echo "skipped: first release needs a tag or a CHANGELOG heading to compare with"
        exit 0
      fi
    elif ! is_newer "$version" "$floor"; then
      echo "skipped: changelog version $version not newer than $floor"
      exit 0
    fi
    if [[ "$version" != "${cargo_ver%%+*}" ]] && ! is_newer "$version" "$cargo_ver"; then
      echo "skipped: changelog version $version below cargo version $cargo_ver"
      exit 0
    fi

    # The tag-only release publishes from release.yml: one v-tag workflow must
    # read the version from the tag.
    if [[ "$proves" != yes ]]; then
      echo "skipped: release workflow does not take the version from the tag"
      exit 0
    fi

    ignored=""
    while IFS= read -r v; do
      if [[ -n "$v" && "$v" != "$version" ]]; then
        ignored+="${ignored:+, }$v"
      fi
    done <<<"$new_versions"
    if [[ -n "$ignored" ]]; then
      echo "note: ignored new headings: $ignored"
    fi
    tag_only=yes
  fi
fi
tag="v$version"

if [[ "$kind" == rein ]]; then
  # The package name, not the repo name, is the name callers import.
  install=(rein install -g "$pkg_name@github:$repo#$tag")
  retry=("${install[@]}")
else
  install=(cargo install --git "https://github.com/$repo" --tag "$tag" \
    --locked "$crate")
  # The retry forces the install: cargo skips a crate it already holds.
  retry=(cargo install --force --git "https://github.com/$repo" --tag "$tag" \
    --locked "$crate")
fi

# A 404 means the tag is free; any other error stops the release. A tag at this
# merge commit was made by an earlier run of this merge: it is this release.
tag_exists=""
if gh api "repos/$repo/git/ref/tags/$tag" >/dev/null 2>"$errs"; then
  tag_exists=yes
  stands="The merge stands, and the tag $tag exists."
elif ! grep -q 'HTTP 404' "$errs"; then
  failed "read tag $tag: $(tr '\n' ' ' <"$errs")"
  exit 1
fi

tagged_before=""
if [[ "$tag_exists" == yes ]]; then
  if ! tag_sha="$(gh api "repos/$repo/commits/$tag" --jq .sha 2>"$errs")"; then
    failed "read tag $tag commit: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  [[ "$tag_sha" != "$sha" ]] || tagged_before=yes
fi

# A rein program has no CHANGELOG check: compare its package.json version with
# the commit before this PR, as the rust path does with Cargo.toml. An unbumped
# PR never tags: the default branch may hold part of a split stack, untagged.
if [[ "$kind" == rein && -z "$tagged_before" ]]; then
  if [[ -z "$stack_base" ]] &&
    ! stack_base="$(before_pr "$number" "$sha" 2>"$errs")"; then
    failed "read the commit before $sha: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if base_pkg="$(gh api "repos/$repo/contents/package.json?ref=$stack_base" \
    --jq .content 2>"$errs")"; then
    base_version="$(printf '%s' "$base_pkg" | base64 -d | node -e '
      const p = JSON.parse(require("fs").readFileSync(0, "utf8"));
      console.log(p.version || "");
    ')"
  elif grep -q 'HTTP 404' "$errs"; then
    base_version=""
  else
    failed "read base package.json: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if [[ "$base_version" == "$version" ]]; then
    echo "warning: merged change is unreleased; version $version not bumped"
    if [[ -z "$tag_exists" ]]; then
      echo "skipped: version $version not bumped"
      exit 0
    fi
  fi
fi
if [[ "$tag_exists" == yes && -z "$tagged_before" ]]; then
  echo "skipped: tag $tag exists"
  exit 0
fi

# A Rein program's installed callers must pass rein check on the new version before
# the tag. The candidate is the merge commit. A temp XDG_CONFIG_HOME, which rein
# reads before HOME, links the installed programs and this one at the candidate,
# so the real install does not change.
if [[ "$kind" == rein ]] &&
  { [[ -z "$tagged_before" ]] || is_newer "$version" "$(installed_version)"; }; then
  cand="$(mktemp -d)"
  if ! gh repo clone "$repo" "$cand/src" >/dev/null 2>"$errs"; then
    failed "clone $repo for the candidate: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  if ! git -C "$cand/src" checkout -q "$sha" 2>"$errs"; then
    failed "check out $sha for the candidate: $(tr '\n' ' ' <"$errs")"
    exit 1
  fi
  installed="${REIN_PROGRAMS_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rein/programs/npm/node_modules}"
  programs="$installed"
  installed="$(cd "$programs" && pwd)" ||
    { failed "no programs folder at $programs" "Install a rein program there, then run pr-merge again."; exit 1; }
  xdg="$cand/cfg"
  cfg="$xdg/rein/programs/npm/node_modules"
  mkdir -p "$(dirname "$cfg/$pkg_name")"
  ln -s "$cand/src" "$cfg/$pkg_name"
  # Every installed program, scoped ones as @scope/name, is linked for the imports.
  # The glob with no match stays literal, so -d skips it.
  rels="$(cd "$installed" && printf '%s\n' [!@]*/ @*/*/ | sed 's#/$##')"
  while IFS= read -r rel; do
    [[ -n "$rel" && -d "$installed/$rel" && "$rel" != "$pkg_name" ]] || continue
    mkdir -p "$(dirname "$cfg/$rel")"
    ln -s "$installed/$rel" "$cfg/$rel"
  done <<<"$rels"
  # Peer imports resolve through the programs manifest and lockfile: copy both.
  mkdir -p "$xdg/rein/programs/npm"
  for f in package.json pnpm-lock.yaml; do
    if [[ -f "$installed/../$f" ]]; then
      cp "$installed/../$f" "$xdg/rein/programs/npm/$f" ||
        { failed "copy $f for the candidate"; exit 1; }
    fi
  done
  esc="$(sed 's/[][\\.*^$+?(){}|]/\\&/g' <<<"$pkg_name")"
  broken=0
  while IFS= read -r rel; do
    [[ -n "$rel" && -d "$installed/$rel" && "$rel" != "$pkg_name" ]] || continue
    grep -rqE --include='*.rein' --exclude-dir=node_modules "from \"$esc(/[^\"]*)?\"" \
      "$installed/$rel" || continue
    code=0
    XDG_CONFIG_HOME="$xdg" rein check "$cfg/$rel" >"$cand/check.out" 2>&1 || code=$?
    if [[ $code -ne 0 ]] || grep -q 'error:' "$cand/check.out"; then
      first="$(grep -m1 'error:' "$cand/check.out" || head -n 1 "$cand/check.out")"
      echo "caller broken: $rel ${first:-rein check exit $code}"
      broken=$((broken + 1))
    fi
  done <<<"$rels"
  if [[ "$broken" -gt 0 ]]; then
    state="the tag is not made"
    [[ -z "$tagged_before" ]] || state="it is not installed"
    failed "tag blocked: $pkg_name $version breaks $broken caller(s); $state" \
      "Fix the callers named above, then run pr-merge again."
    exit 1
  fi
fi

# A new public version below the newest one can not be taken back. A tag-only
# release has this check above.
if [[ -z "$tagged_before" && "$kind" == rust && "${tag_only:-}" != yes ]]; then
  read_tag_max
  if is_newer "$tag_max" "$version"; then
    echo "skipped: version $version is below the newest tag v$tag_max. When that" \
      "tag already has this merge, do nothing. Else set a version above it in a" \
      "pull request, with the waiting notes under its heading."
    exit 0
  fi
fi

if [[ -z "$tagged_before" ]]; then
  if ! gh api "repos/$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$sha" \
    >/dev/null 2>"$errs"; then
    # A tag workflow can make the tag while the callers are checked.
    create_err="$(tr '\n' ' ' <"$errs")"
    if [[ "$(gh api "repos/$repo/commits/$tag" --jq .sha 2>/dev/null)" != "$sha" ]]; then
      failed "create tag $tag: $create_err"
      exit 1
    fi
  else
    echo "tagged: $tag on $sha"
  fi
  stands="The merge stands, and the tag $tag exists."
fi

# release.yml publishes the artifacts of a tag-only release: no install here.
if [[ "${tag_only:-}" == yes ]]; then
  echo "released: $tag (tag only, release.yml publishes)"
  exit 0
fi

# An earlier run made this tag at this commit: install only when the installed
# version is missing or older, so a rerun never downgrades it.
if [[ -n "$tagged_before" ]] && ! is_newer "$version" "$(installed_version)"; then
  echo "released: $tag (tagged earlier at this merge commit)"
  exit 0
fi

# The install output is kept. The installed version is read back and must equal
# the tag's version; a mismatch retries the install once. A failed install
# leaves the tag in place.
install_out=""
found=""
for attempt in 1 2; do
  if [[ "$attempt" == 2 ]]; then
    cmd=("${retry[@]}")
  else
    cmd=("${install[@]}")
  fi
  if ! attempt_out="$("${cmd[@]}" 2>&1)"; then
    install_out+="$attempt_out"$'\n'
    failed "tag $tag created; install it by hand: ${install[*]}" \
      "Then run pr-merge again on the merged pull request."
    printf '%s\n' "$install_out"
    exit 1
  fi
  install_out+="$attempt_out"$'\n'
  found="$(installed_version)"
  # The install swaps the new copy in after it returns: a read right after can
  # still see the old version. Wait once, then read again, before any retry.
  if [[ "$found" != "$version" ]]; then
    sleep "${RELEASE_REREAD_SECONDS:-3}"
    found="$(installed_version)"
  fi
  if [[ "$found" == "$version" ]]; then
    break
  fi
done
if [[ "$found" != "$version" ]]; then
  failed "tag $tag created; installed ${found:-none} not $version; install it by hand: ${install[*]}" \
    "Then run pr-merge again on the merged pull request."
  printf '%s\n' "$install_out"
  exit 1
fi
# A Rein program's manifest pin must name this tag too, or the release is not installed.
if [[ "$kind" == rein ]]; then
  programs_dir="${REIN_PROGRAMS_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rein/programs/npm/node_modules}"
  manifest="$programs_dir/../package.json"
  # pnpm writes the pin as github:o/r#tag or as git+https://github.com/o/r.git#tag.
  pin_ok() { [[ "$1" == "github:$repo#$tag" || "$1" == "git+https://github.com/$repo.git#$tag" || "$1" == "git+https://github.com/$repo#$tag" ]]; }
  pin="$(manifest_pin "$manifest")"
  if ! pin_ok "$pin"; then
    sleep "${RELEASE_REREAD_SECONDS:-3}"
    pin="$(manifest_pin "$manifest")"
  fi
  if ! pin_ok "$pin"; then
    shown="${pin##*#}"
    failed "tag $tag created; manifest pin for $pkg_name is ${shown:-none}, not $tag" \
      "Install it by hand: ${install[*]}. Then run pr-merge again."
    exit 1
  fi
fi
echo "installed: $tag"
# A Rein program's caller lines come before released:, which stays the last line.
# A missing or failing check-callers.sh stops here: no released: line is printed.
if [[ "$kind" == rein ]]; then
  # $0 is the copy the install replaces: read the installed pr-merge instead.
  pm_dir="$(readlink -f "${REIN_PR_MERGE_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-merge}" 2>/dev/null || printf %s "${REIN_PR_MERGE_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-merge}")"
  callers="$pm_dir/scripts/check-callers.sh"
  if [[ ! -f "$callers" ]]; then
    failed "check-callers.sh is missing at $callers; $tag is not reported released" \
      "Install pr-merge again, then run it again on the merged pull request." >&2
    exit 1
  fi
  if ! "$callers" "$pkg_name" "$version"; then
    failed "check-callers.sh failed for $pkg_name $version; $tag is not reported released" \
      "Install pr-merge again, then run it again on the merged pull request." >&2
    exit 1
  fi
fi
if [[ -n "$tagged_before" ]]; then
  echo "released: $tag (tagged earlier at this merge commit)"
else
  echo "released: $tag"
fi
