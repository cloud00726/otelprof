# 开发环境

本文说明从源码构建、运行测试与完整验收所需的工具链，以及如何可复现地配置。

## 依赖总览

| 工具 | 用于 | 运行已编译 CLI 是否需要 | 从源码构建是否需要 | 完整验收是否需要 |
| --- | --- | --- | --- | --- |
| Native C 编译器（clang/gcc） | 构建 Native CLI | 否 | 是 | 是 |
| MoonBit（`moon`/`moonc`/`moonfmt`） | 编译、测试、格式化 | 否 | 是 | 是 |
| Go | 构建互操作工具、Go 对拍 | 否 | 是（仅互操作） | 是 |
| Python 3 | 集成验收、schema 重生成、基准 | 否 | 否 | 是 |
| Node.js | JavaScript 后端测试 | 否 | 否 | 是 |

普通用户只需运行已编译好的 Native CLI（`_build/bin/otelprof`），
不需要安装 Go、Python 或 Node.js。

## 实际测试平台

最低编译器版本为 `moonc 1.0.0-rc3`，由 `scripts/check-env.sh` 校验。CI 固定到下方编译器构建版本。本地验证环境如下。

- macOS 27.2.1（arm64，Apple M6）
- `moon 0.1.20261218 (6ec65ea)`、`moonc v1.0.0-rc3+59b6157b9`
- `go1.26.4 darwin/arm64`
- `Apple clang version 21.0.0`
- Python 3.9.6
- Node.js 优先使用 `NODE_BIN`，其次使用项目内的 `.local/node/bin/node`，最后查找系统 PATH。新克隆需自行安装 Node.js。

Linux 平台通过 GitHub Actions（`ubuntu-latest` / `macos-latest`）验证，
见 [.github/workflows/check.yml](../../.github/workflows/check.yml)。

## macOS 安装建议

使用 Homebrew：

~~~sh
brew install moonbit go python node
~~~

若 `node` 安装在非默认位置，或希望显式指定其目录，见下方「环境变量覆盖」。

## Linux 安装建议

推荐通过各发行版包管理器安装 Go、Python 3、Node.js 与 `clang`/`gcc`。
MoonBit 使用官方安装脚本：

~~~sh
curl --fail --show-error --silent --location \
  https://cli.moonbitlang.com/install/unix.sh -o /tmp/install-moonbit.sh
bash /tmp/install-moonbit.sh 1.0.0-rc3+59b6157b9
export PATH="$HOME/.moon/bin:$PATH"
~~~

CI 中的具体安装步骤见 [check.yml](../../.github/workflows/check.yml)。

## 工具链配置

### 本地工具链（可选）

项目可使用 `.local/` 下的本地 MoonBit、Go 工具链与缓存。
该目录属于个人配置，不会提交到 Git，也**不是必需的**；
没有 `.local/` 时自动回退到系统工具链。

集中加载逻辑在 [scripts/env.sh](../../scripts/env.sh)。在项目根目录加载。Bash 和 Zsh 也支持从其他目录按绝对路径加载。POSIX sh 从其他目录加载时先设置 OTELPROF_ROOT。

~~~sh
. scripts/env.sh
# 或使用绝对路径
OTELPROF_ROOT=/绝对/路径
. "$OTELPROF_ROOT/scripts/env.sh"
~~~

`env.sh` 只修改当前 shell，不写入任何用户配置文件。

### 环境变量覆盖

| 变量 | 作用 |
| --- | --- |
| `NODE_BIN` | 指向包含 `node` 可执行文件的目录，会加入 `PATH` 前置 |
| `MOON_HOME` | MoonBit 工具链根目录（存在 `.local/moon` 时自动设置） |
| `GOMODCACHE` / `GOCACHE` | Go 模块缓存与构建缓存（存在 `.local` 时自动设置） |

查找顺序：用户显式提供的路径 → 项目本地工具链 → 系统 `PATH` →
macOS 常见包管理器目录（`/opt/homebrew/bin`、`/usr/local/bin`）。

Node.js 示例：

~~~sh
export NODE_BIN=/path/to/node-dir
. scripts/env.sh
node --version
~~~

## 环境检查

[scripts/check-env.sh](../../scripts/check-env.sh) 报告全部必要工具的
可用性、路径与版本，缺失时一次性列出并返回非零退出码：

~~~sh
scripts/check-env.sh
# 从其他目录：
/绝对/路径/scripts/check-env.sh
~~~

## 完整验收

Python 验收依赖断言。若环境设置了 `PYTHONOPTIMIZE`，先执行 `unset PYTHONOPTIMIZE`。脚本在优化模式下会明确退出。v0.10.1 新增 `python3 -B -m tests.regressions`，涵盖参数预检、资源限制及 60 组固定种子对照。CI 同时执行 `moon test --target native --release`。

~~~sh
. scripts/env.sh
scripts/check.sh
~~~

`scripts/check.sh` 依次执行环境检查、schema 一致性、格式、四个后端测试、
Native 构建、Go 互操作、23 组 CLI/Go 验收、79 字段变异、基准结构检查、
打包与独立消费验证、版本校验和 JS Playground 回归。执行 `scripts/coverage.sh` 可生成核心库覆盖率报告。

快速模式（保留全部 MoonBit 检查，跳过 Go/Python/打包/消费）：

~~~sh
scripts/check.sh --quick
~~~

## 性能测试

~~~sh
. scripts/env.sh
scripts/check.sh           # 先完成构建，产出 _build/bin/otelprof 与 otelprof-interop
python3 benchmarks/run.py \
  --cli _build/bin/otelprof \
  --interop _build/bin/otelprof-interop \
  --repetitions 3
~~~

默认运行 96 帧与 384 帧共享调用栈基准；也可指定 `--stack-depths 96 384`、
提高 `--repetitions` 或用 `--output` 保存结果。详见
[benchmarks.md](benchmarks.md)。

## 常见问题

### `moon test --target js src` 报 `node: command not found`

JavaScript 后端需要 Node.js。设置 `NODE_BIN` 或把 `node` 所在目录加入 `PATH`，
然后重新加载 `env.sh` 并重跑。不要把这个检查静默跳过。

### `check-env.sh` 报缺少依赖

运行 `scripts/check-env.sh` 查看具体缺失项及建议；安装后重新加载 `env.sh`。

### 从其他目录调用脚本时工具找不到

脚本内部以自身位置定位项目根目录，不依赖 `$PWD`。直接以绝对路径调用：

~~~sh
OTELPROF_ROOT=/绝对/路径
. "$OTELPROF_ROOT/scripts/env.sh"
/绝对/路径/scripts/check.sh
~~~

### 不修改全局 shell 配置

`env.sh` 只在当前 shell 生效。若想长期使用，可把 `NODE_BIN` 等
显式配置放到你自己的 shell 配置文件中（项目不替你修改）。
