#!/bin/sh
# Offline checks of a due release: release-due.sh with a stub gh, and the
# walk that tells the agent to release without the owner.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# is <name> <wanted> <got>
is() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    echo "FAIL $1: wanted [$2], got [$3]"
    fail=1
  fi
}
# has <name> <text> <output>
has() {
  case $3 in
    *"$2"*) echo "ok   $1" ;;
    *) echo "FAIL $1: no [$2] in: $3"; fail=1 ;;
  esac
}

# next <latest> <notes>: the next version for these unreleased notes.
next() {
  printf '# Changelog\n\n## [Unreleased]\n\n%b\n\n## [0.0.9] - 2026-01-01\n\n### Removed\n\n- old\n' "$2" |
    scripts/release-due.sh next "$1"
}
is "no notes print no version" "" "$(next 1.2.3 '')"
is "headings alone print no version" "" "$(next 1.2.3 '### Added')"
is "a note that starts with an issue number is a note" 1.2.4 "$(next 1.2.3 '#12: a fix')"
is "a fix raises the patch" 1.2.4 "$(next 1.2.3 '### Fixed\n\n- a')"
is "an addition raises the minor" 1.3.0 "$(next 1.2.3 '### Added\n\n- a')"
is "a breaking entry raises the major" 2.0.0 "$(next 1.2.3 '### Changed\n\n- **Breaking (Rust):** a')"
is "a removal raises the major" 2.0.0 "$(next 1.2.3 '### Removed\n\n- a')"
is "below 1.0.0 a breaking entry raises the minor" 0.3.0 "$(next 0.2.1 '### Added\n\n- b\n\n### Changed\n\n- **Breaking:** a')"
is "below 1.0.0 an addition raises the patch" 0.2.2 "$(next 0.2.1 '### Added\n\n- a')"
is "a lowercase breaking entry counts" 2.0.0 "$(next 1.2.3 '- breaking: the API')"
is "a breaking entry that spares others counts" 2.0.0 "$(next 1.2.3 '- **Breaking:** a, not breaking for b')"
for form in '### Breaking Changes\n\n- x' '### Breaking\n\n- x' '- **[Breaking]** drop x' \
  '- **api:** Breaking change' '- Drop x. Breaking: use y' '- ⚠️ Breaking: x' '1. Breaking: x'; do
  is "breaking form: $form" 2.0.0 "$(next 1.2.3 "$form")"
done
is "BREAKING counts anywhere in an entry" 2.0.0 "$(next 1.2.3 '- a (BREAKING)')"
is "a note that denies a breaking change is no breaking entry" 1.2.4 "$(next 1.2.3 '- a. This is not a breaking change.')"
is "non-breaking is no breaking entry" 1.2.4 "$(next 1.2.3 '### Fixed\n\n- non-breaking space')"
printf '' | scripts/release-due.sh next v1 >/dev/null 2>&1
is "a bad version is a usage error" 2 "$?"

# The stub answers from FAKE_* and logs each call; a written body is kept.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  *"/pulls?state=all&head=o:release/v0.3.0"*) [ -z "$FAKE_PRS" ] || printf '%b\n' "$FAKE_PRS" ;;
  *"/git/ref/heads/release/v0.3.0"*) echo old456 ;;
  *"/pulls?state=open"*) [ "$FAKE_OPEN" = none ] || echo "$FAKE_OPEN" ;;
  *" --jq .default_branch") echo main ;;
  *"/git/ref/heads/main"*) echo abc123 ;;
  *"/contents/CHANGELOG.md?ref=abc123 --jq .sha") echo blob1 ;;
  *"/contents/CHANGELOG.md?ref=abc123 --jq .content")
    [ "$FAKE_B64" = bad ] && { echo '%%%'; exit 0; }
    [ -n "$FAKE_LOG_FILE" ] && { base64 <"$FAKE_LOG_FILE"; exit 0; }
    printf '%s\n' "$FAKE_LOG" | base64 ;;
  *"-X POST repos/o/r/git/refs"*)
    [ "$FAKE_CREATE" = exists ] && { echo "gh: Reference already exists (HTTP 422)" >&2; exit 1; }
    [ "$FAKE_CREATE" = fail ] && { echo "gh: HTTP 403" >&2; exit 1; }
    echo '{}' ;;
  *"-X PATCH "*) ;;
  *"-X DELETE "*) [ "$FAKE_DELETE" = fail ] && { echo "gh: HTTP 502" >&2; exit 1; }; true ;;
  *"-X PUT "*) cat >"$LOG.put" ;;
  *"-X POST repos/o/r/pulls"*)
    cat >"$LOG.pull"
    [ "$FAKE_PULL" = fail ] && { echo "gh: HTTP 500" >&2; exit 1; }
    echo https://github.com/o/r/pull/9 ;;
  *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh"
LOG_TEXT='# Changelog

## [Unreleased]

### Fixed

- a

## [0.2.1] - 2026-11-24

[Unreleased]: https://github.com/o/r/compare/v0.2.1...HEAD'
# open_pr [VAR=value ...]: run the script for v0.3.0.
open_pr() {
  rm -f "$tmp/log" "$tmp/log.put" "$tmp/log.pull"
  env PATH="$tmp/bin:$PATH" LOG="$tmp/log" FAKE_OPEN=none FAKE_LOG="$LOG_TEXT" \
    FAKE_PULL=ok FAKE_PRS='closed main https://github.com/o/r/pull/5' "$@" bash scripts/release-due.sh open o/r#7 v0.3.0 2>&1
}
is "it opens the release pull request" "opened: https://github.com/o/r/pull/9" "$(open_pr)"
wrote=$(jq -r .content "$tmp/log.put" | base64 -d)
has "the heading holds the version, above the notes" "## [Unreleased]

## [0.3.0] - $(date -u +%F)

### Fixed" "$wrote"
has "the compare links move on" '[Unreleased]: https://github.com/o/r/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/o/r/compare/v0.2.1...v0.3.0' "$wrote"
is "it replaces the file it read" blob1 "$(jq -r .sha "$tmp/log.put")"
is "it writes to the release branch only" release/v0.3.0 "$(jq -r .branch "$tmp/log.put")"
has "the body states the whole version rule" 'not below the version in Cargo.toml' "$(jq -r .body "$tmp/log.pull")"
has "the body names the merged pull request" 'o/r#7' "$(jq -r .body "$tmp/log.pull")"
is "an open release pull request is used again" "opened: https://github.com/o/r/pull/8" \
  "$(open_pr FAKE_OPEN='main release/v0.3.0 https://github.com/o/r/pull/8')"
is "then nothing is written" 0 "$(grep -c -e '-X ' "$tmp/log")"
is "a higher open one is used too" "opened: https://github.com/o/r/pull/8" \
  "$(open_pr FAKE_OPEN='main release/v0.10.0 https://github.com/o/r/pull/8')"
has "a lower open one is named, and never used" \
  'https://github.com/o/r/pull/8 is open for a lower version. The merge stands, and no release was made. Close it' \
  "$(open_pr FAKE_OPEN='main release/v0.2.9 https://github.com/o/r/pull/8')"
is "a release pull request into another branch is not used" \
  "opened: https://github.com/o/r/pull/9" \
  "$(open_pr FAKE_OPEN='develop release/v0.3.0 https://github.com/o/r/pull/8')"
has "a version the changelog has fails" 'CHANGELOG.md already has its heading. The merge stands' \
  "$(open_pr FAKE_LOG="## [Unreleased]
## [0.3.0] - x")"
out=$(open_pr FAKE_LOG='## [0.1.0]')
is "a failure with no other error names none" 0 "$(printf '%s' "$out" | grep -c 'Error:')"
has "a changelog with no Unreleased heading fails" 'CHANGELOG.md has no ## [Unreleased] heading. The merge stands' \
  "$(open_pr FAKE_LOG='## [0.1.0]')"
out=$(open_pr FAKE_PULL=fail)
has "a refused pull request fails with its cause" 'failed: could not open the release pull request. The merge stands' "$out"
has "the failure names the error and the run code" 'Error: gh: HTTP 500. Run code: ' "$out"
is "the failure is one line" 1 "$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
has "and its branch is deleted" '-X DELETE repos/o/r/git/refs/heads/release/v0.3.0' "$(cat "$tmp/log")"
out=$(open_pr FAKE_PULL=fail FAKE_DELETE=fail)
has "a failed clean-up is named, with the first error" \
  'Error: gh: HTTP 500; delete release/v0.3.0: gh: HTTP 502. Run code: ' "$out"
has "and it says what comes next" 'Delete the branch release/v0.3.0, then run pr-merge again.' "$out"
out=$(open_pr FAKE_CREATE=exists)
has "an old branch of a closed release pull request starts again" \
  "opened: https://github.com/o/r/pull/9" "$out"
has "and its old commit is named" 'It was at old456.' "$out"
has "at the head of the default branch" \
  '-X PATCH repos/o/r/git/refs/heads/release/v0.3.0 -f sha=abc123 -F force=true' "$(cat "$tmp/log")"
has "a branch with no pull request is left alone" \
  'it exists and has no pull request. The merge stands' "$(open_pr FAKE_CREATE=exists FAKE_PRS=)"
has "and a run at the same time is not disturbed" 'Another run can be opening it' \
  "$(open_pr FAKE_CREATE=exists FAKE_PRS=)"
has "a branch of an open pull request into another branch is left alone" \
  'https://github.com/o/r/pull/6 is open from it into another branch. The merge stands' \
  "$(open_pr FAKE_CREATE=exists FAKE_PRS='open develop https://github.com/o/r/pull/6\nclosed main https://github.com/o/r/pull/5')"
is "a release pull request that another run just opened is used" \
  "opened: https://github.com/o/r/pull/7" \
  "$(open_pr FAKE_CREATE=exists FAKE_PRS='open main https://github.com/o/r/pull/7')"
is "and nothing changes it" 0 "$(grep -c -e '-X PATCH' -e '-X DELETE' "$tmp/log")"
has "another branch error fails" 'failed: could not create the branch release/v0.3.0.' "$(open_pr FAKE_CREATE=fail)"
out=$(open_pr FAKE_B64=bad)
has "an unreadable changelog fails with its cause" 'failed: could not decode CHANGELOG.md. The merge stands' "$out"
has "and names the decode error" 'Error: base64: ' "$out"
mkdir "$tmp/noawk" && printf '#!/bin/sh\nexit 3\n' >"$tmp/noawk/awk" && chmod +x "$tmp/noawk/awk"
has "an unexpected stop points at the output above" \
  'Error: see the output above. Run code: ' "$(open_pr PATH="$tmp/noawk:$tmp/bin:$PATH")"
mkdir "$tmp/nojq" && printf '#!/bin/sh\necho "jq: broken" >&2\nexit 3\n' >"$tmp/nojq/jq" && chmod +x "$tmp/nojq/jq"
has "a broken jq is named" 'Error: jq: broken' "$(open_pr PATH="$tmp/nojq:$tmp/bin:$PATH")"
big="## [Unreleased]
$(awk 'BEGIN { for (i = 0; i < 3000; i++) print "- a long release note, line " i ", with some more words in it" }')"
printf '%s\n' "$big" >"$tmp/big"
is "a changelog over the argument limit is written" "opened: https://github.com/o/r/pull/9" \
  "$(open_pr FAKE_LOG_FILE="$tmp/big" FAKE_LOG=)"
has "a usage error has a run code" 'Run code: ' "$(scripts/release-due.sh open 2>&1)"

# The walk: a due release opens the pull request, then the agent releases it.
F=finish_merged
RP=merge_commit/merge/merge_checked/merge_once/release_program
AR=merge_commit/merge/merge_checked/merge_once/after_release
# The Centy close answers before the after-merge steps: nothing to close.
walk() { rein step --root . --json --input pr=PR --entry $F --answer "$AR.centy={\"outcome\":\"none\",\"line\":\"none\"}" "$@" 2>&1 | sed 's/\\n */ /g'; }
DUE="$F.release={\"outcome\":\"due\",\"line\":\"due: https://github.com/o/r/pull/9\"}"
# A variable: bash 3.2 (/bin/sh on macOS) brace-expands this JSON inside "$(...)".
DONE="$F.release>$RP.done={\"outcome\":\"due\",\"line\":\"due: x\"}"
has "a due release step answers with its line" 'The release of PR is due' \
  "$(walk --answer "$DONE" | sed 's/the release/The release/')"
has "a due release does the after-merge steps first" "$AR/release_end.ended>@after-merge/" "$(walk --answer "$DUE")"
out=$(walk --answer "$DUE" --answer "$AR/release_end.ended={\"result\":\"done\"}")
has "then the agent releases it now" 'line: due: https://github.com/o/r/pull/9 Release it now' "$out"
has "with the notes that merged later" 'move it under that heading and push the change' "$out"
has "with pr-handling" '--flow pr-handling' "$out"
has "and never waits for the owner" 'Do not ask the owner and do not wait for an approval' "$out"
exit $fail
