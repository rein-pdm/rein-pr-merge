#!/bin/sh
# Point git at .githooks so the pre-push gate runs on every push. The package's
# prepare script runs this on npm ci and npm install. It sets the path only when
# this folder is the root of its own git work tree (a clone or a worktree), so an
# install inside another repository never changes that repository's hooks.
# shortcut: npm --ignore-scripts skips prepare, so that clone has no pre-push gate.
here=$(pwd -P)
top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
[ "$top" = "$here" ] && [ -f .githooks/pre-push ] || exit 0
git config core.hooksPath .githooks || exit 1
