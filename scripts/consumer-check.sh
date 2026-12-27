#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=$(sed -n 's/^version = "\([^"]*\)"$/\1/p' "$root/moon.mod")
module=$(sed -n 's/^name = "\([^"]*\)"$/\1/p' "$root/moon.mod")
archive="$root/_build/publish/$(printf '%s' "$module" | tr / -)-$version.zip"
if test "$#" -gt 0; then archive=$1; fi
work=$(mktemp -d /tmp/otelprof-consumer.XXXXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
mkdir "$work/library" "$work/consumer"
python3 - "$archive" "$work/library" <<'PY'
import sys
from zipfile import ZipFile

with ZipFile(sys.argv[1]) as package:
    required = {
        "moon.mod", "src/diff.mbt", "src/schema.mbt", "cmd/main/main.mbt",
        "scripts/check-schema.sh", "fixtures/a.pb", "examples/consumer/moon.mod",
        "examples/consumer/moon.pkg", "examples/consumer/main.mbt",
    }
    missing = required.difference(package.namelist())
    if missing:
        sys.exit(f"Source archive is missing: {sorted(missing)}")
    package.extractall(sys.argv[2])
PY
cp "$work/library"/examples/consumer/moon.mod "$work/library"/examples/consumer/moon.pkg \
  "$work/library"/examples/consumer/main.mbt "$work/consumer/"
test -f "$work/library/moon.mod"
printf 'members = ["library", "consumer"]\n' > "$work/moon.work"
moon -C "$work" run consumer --target native
