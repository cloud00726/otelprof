#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

moon version --all
scripts/check-schema.sh
moon fmt --check
moon -C examples/consumer fmt --check
moon check --target native
moon test --target native
moon test --target js src
moon test --target wasm-gc src
moon test --target wasm src
moon build --target native --release
mkdir -p _build/bin
install -m 755 _build/native/release/build/cmd/main/main.exe _build/bin/otelprof
(
  cd interop/go
  test -z "$(gofmt -l .)"
  go build -mod=readonly -trimpath -o ../../_build/bin/otelprof-interop .
  go mod verify
)
python3 -B -m tests.acceptance --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
python3 -B -m tests.release_checks --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
moon package
scripts/consumer-check.sh
