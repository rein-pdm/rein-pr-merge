#!/bin/sh
# Run a gate once more when it fails with "cannot read program".
# shortcut: one retry, no backoff; upgrade to a bounded retry with backoff if the error persists across sessions.
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT
"$@" >"$tmp" 2>&1
rc=$?
cat "$tmp"
if [ "$rc" != 0 ] && grep -F -q "cannot read program" "$tmp"; then
  "$@" >"$tmp" 2>&1
  rc=$?
  cat "$tmp"
fi
exit $rc
