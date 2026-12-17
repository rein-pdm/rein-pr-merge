#!/bin/sh
# Point git at the repo's .githooks folder so the pre-push gate runs.
# npm runs this as the "prepare" script. Outside a git checkout it does nothing.
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
git config core.hooksPath .githooks
