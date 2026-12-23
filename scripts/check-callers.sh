#!/usr/bin/env bash
# After a Rein program release, runs rein check on each installed program that
# imports it. A broken caller gets one open issue in its GitHub repository.
# Usage: check-callers.sh <program-name> <version>
# Prints one line per caller: caller ok: <name>, caller broken: <name> <url>,
# or caller check failed: <name> <reason>. Always exits 0 after the argument
# check, so a caller check never fails a release.
set -uo pipefail

# Cloud sessions refuse GraphQL: scripts/cloud-bin/gh does that work over REST.
[[ "${CLAUDE_CODE_REMOTE:-}" != true ]] || PATH="$(cd "$(dirname "$0")" && pwd)/cloud-bin:$PATH"
if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
  echo "usage: check-callers.sh <program-name> <version>" >&2
  exit 2
fi
prog="$1"
version="$2"
dir="${REIN_PROGRAMS_DIR:-$HOME/.config/rein/programs/npm/node_modules}"
title="Breaks after $prog v$version"
body="$(mktemp)"
out="$(mktemp)"
err="$(mktemp)"
trap 'rm -f "$body" "$out" "$err"' EXIT

# The whole run stays within CHECK_CALLERS_BUDGET seconds (default 150), so the
# release call does not time out. A check gets at most 30 s, and each gh call
# at most 60 s, or the time left. A call with no time left is skipped.
SECONDS=0
budget="${CHECK_CALLERS_BUDGET:-150}"

# gh_limit <name>: sets limit to min(60, time left) for one gh call. Prints the
# skip line and fails when no time is left.
gh_limit() {
  local left=$((budget - SECONDS))
  if ((left <= 0)); then
    echo "caller check skipped: $1 time budget"
    return 1
  fi
  limit=$((left < 60 ? left : 60))
}

# The gh login, read once a caller needs it.
me=""

# A @scope folder holds the callers: its children are checked, not the folder.
callers=()
for top in "$dir"/*/; do
  [[ -d "$top" ]] || continue
  if [[ "$(basename "$top")" == @* ]]; then
    for scoped in "$top"*/; do
      [[ -d "$scoped" ]] && callers+=("$scoped")
    done
  else
    callers+=("$top")
  fi
done

# ${a[@]+...}: bash 3.2 (macOS) calls an empty array unbound under set -u.
for caller in ${callers[@]+"${callers[@]}"}; do
  # The name is "name", or "@scope/name" for a scoped caller.
  rel="${caller#"$dir"/}"
  name="${rel%/}"
  [[ "$name" == "$prog" ]] && continue
  # Escape the regex characters of the name. Match from "X" and from "X/sub".
  esc="$(sed 's/[][\\.*^$+?(){}|]/\\&/g' <<<"$prog")"
  grep -rqE --include='*.rein' --exclude-dir=node_modules "from \"$esc(/[^\"]*)?\"" "$caller" || continue

  left=$((budget - SECONDS))
  if ((left <= 0)); then
    echo "caller check skipped: $name time budget"
    continue
  fi
  ((left > 30)) && left=30
  timeout "$left" rein check "$caller" >"$out" 2>&1
  code=$?
  if [[ $code -eq 124 ]]; then
    echo "caller check failed: $name rein check timed out"
    continue
  fi
  if [[ $code -eq 0 ]] && ! grep -q 'error:' "$out"; then
    echo "caller ok: $name"
    continue
  fi

  # The error lines go to the issue body; the whole output when none match.
  errors="$(grep 'error:' "$out")"
  [[ -n "$errors" ]] || errors="$(cat "$out")"
  # The repository field: "owner/repo", "github:owner/repo" or {url: ...}.
  repo="$(node -e '
    const p = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    let r = p.repository;
    if (r && typeof r === "object") r = r.url;
    const m = typeof r === "string" &&
      r.match(/^(?:github:|https:\/\/github\.com\/)?([^/\s:]+)\/([^/\s]+?)(?:\.git)?\/?$/);
    if (!m) process.exit(1);
    console.log(`${m[1]}/${m[2]}`);
  ' "$caller/package.json" 2>/dev/null)" || repo=""
  if [[ -z "$repo" ]]; then
    echo "caller check failed: $name no GitHub repository in package.json"
    continue
  fi

  # Issues open only in the account's own repos, or in repos it administers.
  # Logins compare in lower case.
  if [[ -z "$me" ]]; then
    gh_limit "$name" || continue
    me="$(timeout "$limit" gh api user --jq .login 2>/dev/null)" || me=""
  fi
  if [[ -z "$me" ]]; then
    echo "caller check failed: $name cannot read the gh login"
    continue
  fi
  owner="${repo%%/*}"
  if [[ "$(tr '[:upper:]' '[:lower:]' <<<"$owner")" != "$(tr '[:upper:]' '[:lower:]' <<<"$me")" ]]; then
    gh_limit "$name" || continue
    admin="$(timeout "$limit" gh api "repos/$repo" --jq .permissions.admin 2>/dev/null)" || admin=""
    if [[ "$admin" != true ]]; then
      echo "caller check failed: $name not an own repo ($owner)"
      continue
    fi
  fi
  gh_limit "$name" || continue
  # The plain list, not --search: the search index lags, so a quick rerun
  # would miss the issue it just opened and open a second one.
  if ! listed="$(timeout "$limit" gh issue list -R "$repo" --state open \
    --limit 1000 --json url,title 2>"$err")"; then
    echo "caller check failed: $name gh issue list failed: $(tr '\n' ' ' <"$err")"
    continue
  fi
  url="$(TITLE="$title" node -e '
    const t = process.env.TITLE;
    const hit = JSON.parse(require("fs").readFileSync(0, "utf8")).find((i) => i.title === t);
    if (hit) console.log(hit.url);
  ' <<<"$listed")"
  if [[ -z "$url" ]]; then
    {
      echo "Found after the release of $prog v$version. \`rein check\` fails:"
      echo
      echo '```text'
      echo "$errors"
      echo '```'
    } >"$body"
    gh_limit "$name" || continue
    if ! url="$(timeout "$limit" gh issue create -R "$repo" --title "$title" --body-file "$body" \
      2>"$err")"; then
      echo "caller check failed: $name gh issue create failed: $(tr '\n' ' ' <"$err")"
      continue
    fi
    url="$(tail -n 1 <<<"$url")"
  fi
  echo "caller broken: $name $url"
done
exit 0
