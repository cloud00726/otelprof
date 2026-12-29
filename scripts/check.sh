#!/bin/sh
# otelprof 完整验收入口。
#
# 默认执行全部检查（含 Go 互操作、Python 验收、打包与独立消费）：
#   scripts/check.sh
# 快速模式（保留全部 MoonBit 检查，跳过 Go/Python/打包/消费）：
#   scripts/check.sh --quick
set -eu
python3 -c 'if not __debug__: raise SystemExit("Python assertions required: disable -O, -OO and PYTHONOPTIMIZE")'

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
OTELPROF_ROOT=$root
. "$root/scripts/env.sh"

quick=false
if test "${1:-}" = "--quick"; then
  quick=true
elif test "$#" -gt 0; then
  printf 'unknown argument: %s\n' "$1" >&2
  printf 'usage: scripts/check.sh [--quick]\n' >&2
  exit 2
fi

# 任何阶段失败时输出失败阶段与退出码，再以原退出码结束。
_stage='startup'
trap 'rc=$?; if test "$rc" -ne 0; then printf "\n[FAIL] stage \"%s\" failed (exit %s)\n" "$_stage" "$rc" >&2; fi; exit "$rc"' EXIT

stage() {
  _stage=$1
  printf '\n== %s ==\n' "$1"
}

printf '== otelprof acceptance ==\n'
printf 'project root: %s\n' "$root"

stage 'environment check'
"$root/scripts/check-env.sh"

stage 'MoonBit toolchain'
moon version --all

stage 'schema consistency'
scripts/check-schema.sh

stage 'MoonBit format'
moon fmt --check

stage 'consumer format'
moon -C examples/consumer fmt --check

stage 'Native static check'
moon check --target native --deny-warn

stage 'Native tests'
moon test --target native

stage 'JavaScript tests'
moon test --target js src

stage 'Wasm-GC tests'
moon test --target wasm-gc src

stage 'Wasm tests'
moon test --target wasm src

stage 'Native release build'
moon build --target native --release
mkdir -p _build/bin
install -m 755 _build/native/release/build/cmd/main/main.exe _build/bin/otelprof

if "$quick"; then
  printf '\nQuick check finished (Go interop, Python acceptance, packaging and consumer were skipped).\n'
  exit 0
fi

stage 'Go interop build and integrity'
(
  cd interop/go
  test -z "$(gofmt -l .)"
  go build -mod=readonly -trimpath -o ../../_build/bin/otelprof-interop .
  go mod verify
)

stage 'benchmark structure checks'
python3 -B -m tests.benchmark_checks

stage 'CLI/Go integration acceptance'
python3 -B -m tests.acceptance --cli _build/bin/otelprof --interop _build/bin/otelprof-interop

stage 'CLI input, optimization and 60 semantic regressions'
python3 -B -m tests.regressions

stage 'Go CPU and heap replay with injected stack rebinding'
python3 -B examples/profile-audit/run.py

if test "${RUNNER_OS:-}" = Linux; then
  stage 'selected implementation mutations in an isolated module'
  python3 -B scripts/mutation-check.py
fi

stage 'release checks'
python3 -B -m tests.release_checks --cli _build/bin/otelprof --interop _build/bin/otelprof-interop

stage 'review references'
python3 scripts/check-versions.py

stage 'MoonBit JS Playground'
scripts/build-web.sh

stage 'package'
moon package

stage 'consumer check'
scripts/consumer-check.sh

printf '\nFull acceptance finished successfully.\n'
