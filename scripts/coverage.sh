#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. scripts/env.sh
out=_build/coverage
mkdir -p "$out"
moon coverage clean
moon test --target native --enable-coverage src
moon coverage report -f summary >"$out/summary.txt"
cat "$out/summary.txt"
moon coverage report -f html -o "$out/html"
test -s "$out/html/index.html"
# Guard measured Native library points, without rounding a near miss upward.
python3 - "$out/summary.txt" <<'PY'
from pathlib import Path
import re
import sys

match = re.search(r"^Total: (\d+)/(\d+)\s*$", Path(sys.argv[1]).read_text(), re.M)
if not match:
    sys.exit("Missing coverage totals")
hit, total = map(int, match.groups())
if not 0 < hit <= total or hit * 100 < 97 * total:
    sys.exit(f"Native core coverage below 97% or invalid: {hit}/{total}")
print(f"Native core coverage: {100*hit/total:.2f}%")
PY
