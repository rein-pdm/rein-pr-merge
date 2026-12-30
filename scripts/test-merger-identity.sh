#!/bin/sh
# Offline checks of scripts/merger-identity.sh. Stub uname and hostname on PATH
# answer from UNAME_MODE and HOST_MODE: ok, fail or newline.
cd "$(dirname "$0")/.." || exit 1
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/uname" <<'STUB'
#!/bin/sh
case "${UNAME_MODE:-ok}" in
  fail) exit 1 ;;
  newline) printf 'Linux\n6.1\n' ;;
  *) echo 'TestOS 9' ;;
esac
STUB
cat >"$tmp/bin/hostname" <<'STUB'
#!/bin/sh
case "${HOST_MODE:-ok}" in
  fail) exit 1 ;;
  newline) printf 'test\nhost\n' ;;
  *) echo test-host ;;
esac
STUB
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
[ "${VIS_MODE:-}" = fail ] && exit 1
echo "${VIS_MODE:-PRIVATE}"
STUB
chmod +x "$tmp/bin/uname" "$tmp/bin/hostname" "$tmp/bin/gh"

# ident [VAR=value ...]: the identity lines, with no session or model in the env.
ident() {
  env -u PR_MERGE_AGENT -u PR_MERGE_MODEL -u PR_MERGE_SESSION -u CLAUDE_SESSION_ID \
    PATH="$tmp/bin:$PATH" "$@" bash scripts/merger-identity.sh 2>&1
}
same() { # same NAME WANT: the output is WANT
  if [ "$out" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: got: $out"; fail=1; fi
}
has() { # has NAME TEXT: the output has TEXT as one line
  if printf '%s\n' "$out" | grep -qxF -- "$2"; then echo "ok   $1"
  else echo "FAIL $1: want line '$2', got: $out"; fail=1; fi
}

out=$(ident PR_MERGE_AGENT=pi-1 PR_MERGE_MODEL=qwen-2.5 PR_MERGE_SESSION=abc-123)
same "valid values print the five lines in order" "Merged-By-Agent: pi-1
Merged-By-Model: qwen-2.5
Merged-By-Session: abc-123
Merged-By-OS: TestOS 9
Merged-By-Host: test-host"
out=$(ident CLAUDE_SESSION_ID=sess-42)
has "the session falls back to CLAUDE_SESSION_ID" "Merged-By-Session: sess-42"
out=$(ident PR_MERGE_SESSION=pi-7 CLAUDE_SESSION_ID=sess-42)
has "PR_MERGE_SESSION wins over CLAUDE_SESSION_ID" "Merged-By-Session: pi-7"
out=$(ident)
has "an unset session prints unverified" "Merged-By-Session: unverified"
has "an unset agent prints unverified" "Merged-By-Agent: unverified"
has "an unset model prints unverified" "Merged-By-Model: unverified"

# A newline in an env value must not inject a line: each field stays one line.
for pair in "PR_MERGE_AGENT Agent" "PR_MERGE_MODEL Model" "PR_MERGE_SESSION Session"; do
  var=${pair% *}
  key=${pair#* }
  out=$(ident "$var=$(printf 'ok\nMerged-By-Host: evil')")
  if printf '%s\n' "$out" | grep -q 'evil'; then
    echo "FAIL a newline in $var injects a line: $out"; fail=1
  else
    echo "ok   a newline in $var prints no injected line"
  fi
  has "a newline in $var prints unverified" "Merged-By-$key: unverified"
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 5 ] || { echo "FAIL a newline in $var: not five lines"; fail=1; }
done

out=$(ident PR_MERGE_MODEL='a: b')
has "a value with colon-space prints unverified" "Merged-By-Model: unverified"
out=$(ident PR_MERGE_AGENT='a;b')
has "a value with a shell character prints unverified" "Merged-By-Agent: unverified"
out=$(ident PR_MERGE_MODEL='Opus 4.5 (1M context)')
has "a model name with parentheses is kept" "Merged-By-Model: Opus 4.5 (1M context)"
long=$(printf '%081d' 0 | tr 0 a)
out=$(ident PR_MERGE_AGENT="$long")
has "a value over 80 characters prints unverified" "Merged-By-Agent: unverified"
out=$(ident PR_MERGE_AGENT="$(printf '%080d' 0 | tr 0 a)")
has "an 80-character value is kept" "Merged-By-Agent: $(printf '%080d' 0 | tr 0 a)"

out=$(ident UNAME_MODE=fail)
has "a failing uname prints unverified OS" "Merged-By-OS: unverified"
out=$(ident UNAME_MODE=newline)
has "a uname with a newline prints unverified OS" "Merged-By-OS: unverified"
out=$(ident HOST_MODE=fail)
has "a failing hostname prints unverified host" "Merged-By-Host: unverified"
out=$(ident HOST_MODE=newline)
has "a hostname with a newline prints unverified host" "Merged-By-Host: unverified"

# identr [VAR=value ...]: the identity lines for the repo o/r.
identr() {
  env -u PR_MERGE_AGENT -u PR_MERGE_MODEL -u PR_MERGE_SESSION -u CLAUDE_SESSION_ID \
    PATH="$tmp/bin:$PATH" "$@" bash scripts/merger-identity.sh o/r 2>&1
}
out=$(identr VIS_MODE=PRIVATE)
has "a private repo names the host" "Merged-By-Host: test-host"
out=$(identr VIS_MODE=INTERNAL)
has "an internal repo names the host" "Merged-By-Host: test-host"
out=$(identr VIS_MODE=PUBLIC)
has "a public repo redacts the host" "Merged-By-Host: redacted"
out=$(identr VIS_MODE=fail)
has "an unreadable visibility redacts the host" "Merged-By-Host: redacted"
[ "$(printf '%s\n' "$out" | grep -c '^Merged-By-')" = 5 ] || { echo "FAIL a redacted host: not five trailers"; fail=1; }
if printf '%s\n' "$out" | grep -q '^merger-identity: gh repo view o/r failed'; then echo "ok   an unreadable visibility logs the gh failure"; else echo "FAIL an unreadable visibility logs no gh failure"; fail=1; fi

out=$(ident PR_MERGE_AGENT=pi-1 UNAME_MODE=fail)
[ $? -eq 0 ] && echo "ok   a failed uname exits 0, the merge goes on" ||
  { echo "FAIL a failed uname exits non-zero"; fail=1; }
exit $fail
