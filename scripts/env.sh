#!/bin/sh
# otelprof 开发工具链加载脚本。
#
# 用法（从任意工作目录均可）：
#   . scripts/env.sh
#   # 或：. /绝对/路径/scripts/env.sh
#
# 该脚本只修改当前 shell 的 PATH 与少量环境变量，不写任何用户配置文件。
# 查找顺序：
#   1. 用户显式提供的位置（如 NODE_BIN、MOON_HOME）；
#   2. 项目本地工具链 .local/（如存在）；
#   3. 系统 PATH 中已安装的工具；
#   4. macOS 常见的包管理器目录（/opt/homebrew/bin、/usr/local/bin）。
#
# 没有 .local 目录时仍可完全依赖系统工具链。

# POSIX sh 在 source 时没有标准的脚本路径变量，默认从项目根目录加载。
if test -n "${BASH_SOURCE:-}"; then
  _otelprof_file=$BASH_SOURCE
elif test -n "${ZSH_VERSION:-}"; then
  _otelprof_file=${(%):-%x}
else
  _otelprof_file="${OTELPROF_ROOT:-$PWD}/scripts/env.sh"
fi
_otelprof_root=$(CDPATH= cd -- "$(dirname -- "$_otelprof_file")/.." >/dev/null && pwd) || return 1
unset _otelprof_file

if test -z "${MOON_HOME:-}" && test -d "$_otelprof_root/.local/moon/bin"; then
  MOON_HOME="$_otelprof_root/.local/moon"
fi
if test -n "${MOON_HOME:-}"; then
  PATH="$MOON_HOME/bin:$PATH"
  export MOON_HOME
fi

# 2. 项目本地 Go 工具链及缓存（可选）。
if test -d "$_otelprof_root/.local/go/bin"; then
  PATH="$_otelprof_root/.local/go/bin:$PATH"
fi
if test -d "$_otelprof_root/.local/gomod"; then
  test -n "${GOMODCACHE:-}" || GOMODCACHE="$_otelprof_root/.local/gomod"
  export GOMODCACHE
fi
if test -d "$_otelprof_root/.local/gocache"; then
  test -n "${GOCACHE:-}" || GOCACHE="$_otelprof_root/.local/gocache"
  export GOCACHE
fi

# 3. Node.js：优先尊重用户显式指定的 NODE_BIN（指向包含 node 可执行文件的目录）。
if test -n "${NODE_BIN:-}"; then
  PATH="$NODE_BIN:$PATH"
elif test -x "$_otelprof_root/.local/node/bin/node"; then
  PATH="$_otelprof_root/.local/node/bin:$PATH"
fi

# 4. macOS 常见包管理器目录（Homebrew 的 Apple Silicon 与 Intel 前缀）。
case "$(uname -s)" in
  Darwin)
    for _otelprof_dir in /opt/homebrew/bin /usr/local/bin; do
      case ":$PATH:" in
        *":$_otelprof_dir:"*) ;;
        *)
          if test -d "$_otelprof_dir"; then
            PATH="$PATH:$_otelprof_dir"
          fi
          ;;
      esac
    done
    ;;
esac

export PATH

# 清理临时变量，避免污染调用方环境。
unset _otelprof_root _otelprof_dir
