#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
archive="$root/_build/publish/cyz-otelprof-0.3.0.zip"
if test "$#" -gt 0; then archive=$1; fi
work=$(mktemp -d /tmp/otelprof-consumer.XXXXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
mkdir "$work/library" "$work/consumer"
python3 - "$archive" "$work/library" <<'PY'
import sys
from zipfile import ZipFile

with ZipFile(sys.argv[1]) as package:
    package.extractall(sys.argv[2])
PY
cp "$root"/examples/consumer/moon.mod "$root"/examples/consumer/moon.pkg \
  "$root"/examples/consumer/main.mbt "$work/consumer/"
test -f "$work/library/moon.mod"
printf 'members = ["library", "consumer"]\n' > "$work/moon.work"
moon -C "$work" run consumer --target native
