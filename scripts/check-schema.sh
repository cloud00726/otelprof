#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
proto="$root/third_party/opentelemetry-proto"
if test "$#" -gt 0; then proto=$1; fi
stage=$(mktemp -d /tmp/otelprof-schema.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT HUP INT TERM
python3 "$root/scripts/schema.py" "$proto" > "$stage/schema.mbt"
moonfmt -w "$stage/schema.mbt"
diff -u "$root/src/schema.mbt" "$stage/schema.mbt"
