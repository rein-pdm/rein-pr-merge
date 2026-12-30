#!/bin/sh
# Move the install pin of one repo in a README to a version. Both install forms
# match, and the repo part matches in any case: `rein install -g github:<owner>/<repo>#v...`
# (quoted or not)
# and `rein install -g "<name>@git+https://github.com/<owner>/<repo>(.git)#v..."`.
# Usage: readme-pin-version.sh <owner/repo> <X.Y.Z> <README file>
# Rewrites the file in place when a pin of the repo names another version. Prints
# changed, unchanged (the pin already names the version) or none (no pin of the
# repo). Exits 2 on a usage error.
if [ $# -ne 3 ] || ! printf '%s' "$2" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
  echo "usage: readme-pin-version.sh <owner/repo> <X.Y.Z> <README file>. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date +%s)-$$}" >&2
  exit 2
fi
node -e '
  const fs = require("fs");
  const [repo, ver, file] = process.argv.slice(1);
  const text = fs.readFileSync(file, "utf8");
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const word = (s) => esc(s).replace(/[a-zA-Z]/g, (c) => "[" + c.toLowerCase() + c.toUpperCase() + "]");
  const tag = "v" + ver;
  const ref = "v[0-9][0-9A-Za-z+-]*(?:\\.[0-9A-Za-z+-]+)*";
  const forms = [
    new RegExp(esc("rein install -g ") + "\"?github:" + word(repo) + "#(" + ref + ")", "g"),
    new RegExp(esc("rein install -g \"") + "[^\"@\\s]+@git\\+https://github\\.com/" + word(repo) + "(?:\\.git)?#(" + ref + ")(?=[\"\\s]|$)", "g"),
  ];
  let found = 0;
  let changed = 0;
  let out = text;
  for (const re of forms) {
    out = out.replace(re, (s, t) => {
      found++;
      if (t !== tag) changed++;
      return s.slice(0, s.length - t.length) + tag;
    });
  }
  if (found === 0) {
    console.log("none");
    process.exit(0);
  }
  if (out !== text) fs.writeFileSync(file, out);
  console.log(changed === 0 ? "unchanged" : "changed");
' "$1" "$2" "$3"
