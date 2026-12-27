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
