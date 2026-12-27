#!/bin/sh
# 报告完整验收所需工具的可用性、路径与版本。
#
# 用法（从任意工作目录均可）：
#   scripts/check-env.sh
#   /绝对/路径/scripts/check-env.sh
#
# 退出码：0 表示全部工具可用，1 表示至少缺少一项依赖。
# 一次性报告所有缺失依赖，而不是在第一个失败处停止。
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OTELPROF_ROOT=$root
. "$root/scripts/env.sh"

missing=0

# check <label> <command> [version-arg...]
# 以 command -v 判断可执行性（而非仅检查文件是否存在），并实际运行版本命令确认。
check() {
  label=$1
  cmd=$2
  shift 2
  if ! located=$(command -v "$cmd"); then
    printf '[FAIL] %s not found\n' "$label"
    missing=$((missing + 1))
  elif output=$("$cmd" "$@" 2>&1); then
    printf '[PASS] %s\n       %s\n' "$label" "$located"
    printf '%s\n' "$output" | sed -n '1,2s/^/       /p'
  else
    printf '[FAIL] %s (%s) exited %s\n' "$label" "$located" "$?"
    printf '%s\n' "$output" | sed -n '1,2p'
    missing=$((missing + 1))
  fi
}

printf 'otelprof environment check\n'
printf 'project root: %s\n' "$root"

check 'MoonBit CLI' moon version
check 'MoonBit Compiler' moonc -v
check 'MoonBit Formatter' moonfmt --help
check 'Go' go version
check 'gofmt' gofmt --help
check 'Python 3' python3 --version
check 'Node.js' node --version
check 'Native C compiler' cc --version
check 'diff' diff --version

# Compare the compiler version, independently of the date-based moon CLI.
if command -v moonc >/dev/null && command -v python3 >/dev/null; then
  if ! python3 - "$(moonc -v)" <<'PYTHON'
import re
import sys

version = sys.argv[1].split()[0].split("+")[0].lstrip("v")
match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?", version)
if match:
    base = tuple(map(int, match.groups()[:3]))
    pre = match[4]
    rc = re.fullmatch(r"rc(\d+)", pre or "")
    if base > (1, 0, 0) or (base == (1, 0, 0) and (not pre or (rc and int(rc[1]) >= 3))):
        sys.exit(0)
sys.exit(f"[FAIL] moonc >= 1.0.0-rc3 required, got {version}")
PYTHON
  then
    missing=$((missing + 1))
  fi
fi

if test "$missing" -gt 0; then
  printf '\nEnvironment check failed: %s missing or unusable dependenc%s.\n' \
    "$missing" "$(test "$missing" -eq 1 && printf y || printf ies)"
  printf '\n提示：\n'
  printf '  - Node.js 缺失时，可将包含 node 的目录加入 PATH，或设置 NODE_BIN：\n'
  printf '      export NODE_BIN=/path/to/node-dir\n'
  printf '  - MoonBit/Go 可直接使用项目本地工具链：\n'
  printf '      . scripts/env.sh\n'
  printf '  - 其他安装建议见 docs/development/environment.md\n'
  exit 1
fi

printf '\nEnvironment check passed: all required tools are available.\n'
exit 0
