#!/usr/bin/env bash
# Usage: live-delete.sh <owner/repo> <number> <head sha>
# Fail closed on a merge that would destroy infrastructure: a removed Terraform
# resource or module block needs the owner's comment `approve delete <sha>`.
# Exit 0: nothing is removed, or this head is approved. Exit 1: one refused line.
# A read that fails exits 1.
# shortcut: reads block headers in *.tf only; a removed count or for_each key,
# or another IaC tool, is not seen. Add it when such a delete slips through.
set -euo pipefail
repo=$1 number=$2 sha=$3
trap 'echo "refused: could not read whether $repo#$number deletes live resources"; exit 1' ERR

files="$(gh api --paginate "repos/$repo/pulls/$number/files?per_page=100" --jq '.[] | tojson')"
# A .tf file that loses lines but has no patch text cannot be judged.
hidden="$(jq -r 'select(((.filename | endswith(".tf")) or ((.previous_filename // "") | endswith(".tf")))
  and (.patch == null) and (.deletions > 0 or .status == "removed")) | .filename' <<<"$files")"
if [[ -n "$hidden" ]]; then
  echo "refused: GitHub shows no diff for ${hidden//$'\n'/ }, so a resource delete cannot be ruled out: the owner merges by hand"
  exit 1
fi
patch="$(jq -r 'select((.previous_filename // .filename) | endswith(".tf")) | .patch // empty' <<<"$files")"

# "<sign> <type.name>" per block header; "moved <address>" per added moved source.
blocks="$(awk '
  /^[-+][ \t]*(resource|module)[ \t]+"/ {
    split($0, q, "\"")
    print substr($0, 1, 1), ($0 ~ /^.[ \t]*module/ ? "module." q[2] : q[2] "." q[4])
  }
  /^\+[ \t]*moved[ \t]*\{/ { moved = 1 }
  moved && /from[ \t]*=/ { a = $0; sub(/.*from[ \t]*=[ \t]*/, "", a); sub(/[ \t}].*/, "", a); print "moved", a }
  moved && /\}/ { moved = 0 }
' <<<"$patch")"
gone="$(awk '$1 == "-" { del[$2] = 1 } $1 != "-" { kept[$2] = 1 }
  END { for (a in del) if (!(a in kept)) print a }' <<<"$blocks" | sort | tr '\n' ' ')"
[[ -n "${gone// /}" ]] || exit 0

me="$(gh api user --jq .login)"
approved="$(gh api --paginate "repos/$repo/issues/$number/comments" --jq ".[]
  | select(.user.login == \"$me\" and (.body | test(\"^approve delete $sha\\\\s*$\"))) | .id")"
[[ -z "$approved" ]] || exit 0

echo "refused: this merge deletes live resources: ${gone% }. First check the use of each one (an Auth0 client: tenant logs for its client_id, last 90 days; else the provider audit log). Post one 🤖 comment with that evidence, or 'not checked: <why>', and ask the owner yes or no: reply exactly 'approve delete $sha' to allow it"
exit 1
