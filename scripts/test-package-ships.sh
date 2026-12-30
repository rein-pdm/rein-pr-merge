#!/bin/sh
# Packs the package the way npm publishes it, unpacks the tarball into a new
# folder (the installed copy) and checks that the release scripts ship there,
# executable: release-rein-program.sh runs check-callers.sh from the same folder.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/pack"
tgz=$(npm pack --silent --pack-destination "$tmp/pack" 2>/dev/null | tail -n 1)
if [ -z "$tgz" ] || [ ! -f "$tmp/pack/$tgz" ]; then
  echo "FAIL npm pack made no tarball"
  exit 1
fi
mkdir "$tmp/installed"
tar -xzf "$tmp/pack/$tgz" -C "$tmp/installed"
for f in scripts/check-callers.sh scripts/release-rein-program.sh \
  merge_commit/merge/merge_checked/bump_then_merge/wait_bump/wait-bump.sh; do
  p="$tmp/installed/package/$f"
  if [ -f "$p" ] && [ -x "$p" ]; then
    echo "ok   the installed copy ships $f, executable"
  else
    echo "FAIL the installed copy lacks an executable $f"
    fail=1
  fi
done
exit $fail
