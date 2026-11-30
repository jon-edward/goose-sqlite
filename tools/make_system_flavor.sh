#!/usr/bin/env bash
# Turn this checkout into the system flavor. Changes files only.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import re, pathlib
p = pathlib.Path("raw.goose")
out, inside, seen = [], False, 0
for line in p.read_text().splitlines():
    if line == "// END EXTERNS":
        out.append("}"); inside = False; seen += 1
    if inside:
        line = re.sub(r"^extern fn ", "    fn ", line)
    out.append(line)
    if line == "// BEGIN EXTERNS":
        out.append('extern "sqlite3" {'); inside = True; seen += 1
assert seen == 2 and not inside, "raw.goose: BEGIN/END EXTERNS markers not found"
p.write_text("\n".join(out) + "\n")
PY
cp flavors/system/sqlite.build sqlite.build
rm -rf vendor flavors
