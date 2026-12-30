#!/bin/sh
# Offline checks of scripts/readme-pin-version.sh: both install forms, the repo
# part in any case, another repo left alone, and the usage error.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
check() { # <name> <want> <file content> <owner/repo> <version>
  name=$1 want=$2
  printf '%s\n' "$3" >"$tmp/r.md"
  got=$(sh scripts/readme-pin-version.sh "$4" "$5" "$tmp/r.md")
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name: want $want, got $got"; fail=1; fi
}
check "the github form moves" changed 'rein install -g github:o/r#v0.1.0' o/r 0.2.0
check "the quoted github form moves" changed 'rein install -g "github:o/r#v0.1.0"' o/r 0.2.0
check "the git+https form moves" changed 'rein install -g "pr-handling@git+https://github.com/o/r.git#v0.70.52"' o/r 0.70.54
check "the git+https form without .git moves" changed 'rein install -g "x@git+https://github.com/o/r#v0.1.0"' o/r 0.2.0
check "the repo part matches in any case" changed 'rein install -g "x@git+https://github.com/O/R.git#v0.1.0"' o/r 0.2.0
check "the same version is unchanged" unchanged 'rein install -g "x@git+https://github.com/o/r.git#v0.2.0"' o/r 0.2.0
check "another repo is left alone" none 'rein install -g "x@git+https://github.com/o/rr.git#v0.1.0"' o/r 0.2.0
check "a README with no pin is none" none 'No install line here.' o/r 0.2.0
out=$(sh scripts/readme-pin-version.sh o/r 0.2 "$tmp/r.md" 2>&1)
if [ $? = 2 ]; then echo "ok   a version that is not X.Y.Z exits 2"; else echo "FAIL a version that is not X.Y.Z exits 2"; fail=1; fi
case $out in
  *"Run code: "?*) echo "ok   a usage error has a run code" ;;
  *) echo "FAIL a usage error has a run code: $out"; fail=1 ;;
esac
exit $fail
