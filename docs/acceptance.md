# 项目验收记录

## 2026-12-29 · 主分支验收

从主分支克隆后运行以下命令。历史标签的测试数和网页功能与本节不同。

~~~sh
moon update
scripts/check.sh
moon test --target native --release
scripts/coverage.sh
python3 scripts/mutation-check.py
python3 examples/profile-audit/run.py --live
~~~

- Native 普通和 Release 各 69/69。JS、Wasm GC、Wasm 核心库各 64/64。各后端复用了同一组核心用例。
- [Native 核心库插桩点](https://cloud00726.github.io/otelprof/coverage/)从 1,520 增至 1,619，总数保持 1,650。覆盖率为 98.12%，低于 97% 时脚本退出失败。该指标不含 CLI、Web 和 Go 工具，不能替代分支覆盖。核验模块 330/337，编解码 251/266，摘要 51/53。
- [10 项新增测试](../src/audit_wbtest.mbt)包含 961 对有界穷举、分组歧义、预算截断、整数边界等。另有 23 组 CLI/Go 验收、79 项字段变异和 60 组固定种子回归。
- [实现变异](../scripts/mutation-check.py)独立于输入字段变异。64 项控制组全部通过。取消子键排序、修改计数翻倍、尾部计数取错列、字典限制放宽一项、拒绝深度 64、丢弃截断计数分别导致 4、9、4、1、1、1 项测试失败。六种故障逐一注入，失败用例可能重叠。Linux CI 自动执行。
- [采集器回放](cases.md#profile-audit)固定样例 27 条 CPU 和 10 条堆采样，本机一次实时采集为 30 和 5 条。两次均定位到单条人为错绑，恢复后与原始快照一致。实时采集数值不作为 CI 固定预期。

## 2026-12-28 · v0.10.1 发布基线

[正式发布](https://github.com/cloud00726/otelprof/releases/tag/v0.10.1) · [Playground](https://cloud00726.github.io/otelprof/) · [覆盖率](https://cloud00726.github.io/otelprof/coverage/)

复现时用 `git clone --branch v0.10.1 --depth 1 https://github.com/cloud00726/otelprof.git`，进入目录运行 `moon update`、`scripts/check.sh`、`scripts/demo.sh _build/bin/otelprof`、`moon test --target native --release` 和 `scripts/coverage.sh`。

- Native 普通与 Release 各 59/59，JS、Wasm GC、Wasm 各 54/54。13 项基准结构检查、23 组 CLI/Go 验收、79 项字段变异通过。
- 新增 6 项 CLI 回归，含 60 组种子 20261228 的语义对照。三类各 20 组，分别验证重排与孤立项、删除样本、修改重复样本数值。逐组检查核验、极低诊断预算摘要、压缩及回读。
- Native 核心库单测覆盖 1,520/1,650 个插桩点（92.1%），其中 fingerprint 125/129，validate 162/172，codec 233/266。报告在 `_build/coverage/html/index.html`，Linux CI 也上传覆盖率附件。

## 2026-12-27 · 历史版本 0.10.0（在线页面随新版更新）

[Release](https://github.com/cloud00726/otelprof/releases/tag/v0.10.0) · [Playground](https://cloud00726.github.io/otelprof/) · [覆盖率](https://cloud00726.github.io/otelprof/coverage/) · [案例](cases.md) · [环境](development/environment.md)

~~~sh
git clone --branch v0.10.0 --depth 1 https://github.com/cloud00726/otelprof.git
cd otelprof
moon update
scripts/check.sh
scripts/demo.sh _build/bin/otelprof
scripts/coverage.sh
~~~

使用 moonc 1.0.0-rc3+59b6157b9。Native 52/52，JS、Wasm GC、Wasm 各 47/47。13 项基准结构检查、23 组 CLI/Go 验收和 79 项字段变异。浏览器桥接另测两种候选、Go CPU 与堆数据、压缩文件回读及非法 JSON。

核心库在 Native 单测下覆盖 1,353 / 1,639 个插桩点（82.6%），不含 CLI、前端、Go 和 Python，不能解释为分支覆盖率。固定种子循环共 2,384 轮，其中新增 3 × 128 轮，覆盖重复合并和单样本变更、字典迁移和陈旧引用、摘要与诊断预算对账。详见 [property_wbtest.mbt](../src/property_wbtest.mbt)。

以下为历史结果，命令、工具链和附件仅对应各自版本。

## 2026-12-27 · 0.9.1 工具链升级

在 macOS arm64 使用 `moonc v1.0.0-rc3+59b6157b9` 执行 `scripts/check.sh` 与 `scripts/demo.sh _build/bin/otelprof`。Native 49/49，JS、Wasm GC、Wasm 各 44/44。13 项基准结构检查、23 组 CLI/Go 验收、79 项字段变异均通过。独立示例从本地源码包验证 2 条样本，演示定位到 `service.name → app.go`。旧版 rc1 已在环境检查环节被拒绝。

[当前 CI](https://github.com/cloud00726/otelprof/actions/workflows/check.yml) · [复现步骤](../README.md#复现验收)


## 2026-12-17 · 0.9.0 赛事评审入口

本轮验收使用标签 `v0.9.0`，提交 `e0906768b734ab342d0ee9344d60095a4cb29455`。从该提交克隆到新目录，确认工作树干净，复用已安装的工具链与依赖缓存，重新构建全部项目产物。[评审提交 `e090676`](https://github.com/cloud00726/otelprof/commit/e0906768b734ab342d0ee9344d60095a4cb29455) · [双平台 CI](https://github.com/cloud00726/otelprof/actions/runs/50054724509) · [MoonBit 源码包](https://github.com/cloud00726/otelprof/releases/download/v0.9.0/cyz-otelprof-0.9.0.zip)

| 检查 | 2026-12-17 干净检出结果 |
| --- | --- |
| GitHub Actions | 标签运行 50054724509，Ubuntu 与 macOS 两项作业全部通过 |
| 四后端 | Native 49/49，JS、Wasm GC、Wasm 各 44/44 |
| 集成与发布 | 13 项基准结构测试、22 组 CLI/Go 验收通过。79 个字段变异中，64 个由语义比较检出，15 个由结构校验拒绝。独立 consumer 从源码包验证 2 条样本 |
| 演示 | 合并并回读 4 条样本；正确候选返回 0。错绑候选通过结构检查，语义核验返回 1 并定位资源属性键。压缩移除一个孤立字符串，净减 21 字节 |
| 性能 | macOS arm64、MoonBit 0.1.20261126、Native release。2,000 样本的大量差异小预算 diff 独立运行 3 次，耗时中位数 20.56 ms（20.54–20.57 ms），最大峰值 RSS 11.03 MiB。新增与移除各 1,000，保留详细诊断 0 条 |

发布附件 `cyz-otelprof-0.9.0.zip` 来自该检出的 `moon package`。本地与 GitHub 附件 SHA-256 均为 `6c7e4a054b69b742ee043fdf4b670f855bea23ae9e95fc42baedb207d8c22b84`。

~~~sh
git clone --branch v0.9.0 --depth 1 https://github.com/cloud00726/otelprof.git
cd otelprof
git rev-parse HEAD
moon update
scripts/check.sh
scripts/demo.sh _build/bin/otelprof
python3 benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop --repetitions 3
~~~

## 2026-12-16 · otelprof v0.9.0 升级验收

本机 macOS arm64，MoonBit 0.1.20261126。本轮实现 P0（大量差异小预算 diff 加速）与 P1（diff `--summary`、标准输入 `-`），并完成 0.9.0 发布前收尾（诊断字节预算与 0.8.0 兼容、`--summary` 截断后的变化计数），版本 0.9.0。可复现命令见 [benchmarks.md](development/benchmarks.md) 与 [progress.md](development/progress.md)。

| 项目 | 结果 |
| --- | --- |
| `moon fmt --check` / consumer 格式检查 | PASS |
| `moon check --target native` | PASS |
| Native 测试 | PASS，49/49（含长短诊断边界、骨架跳过、警告让位、摘要剩余计数等新增用例） |
| Wasm-GC / Wasm 测试 | PASS，44/44、44/44 |
| JS 测试 | 未运行（本机无 `node`；`NODE_BIN` 未提供） |
| `moon build --target native --release` / `moon package` | PASS，产出 `cyz-otelprof-0.9.0.zip` |
| 诊断预算与 0.8.0 对照 | PASS，同一深/浅栈输入、同一预算下 0.8.0 与修复版保留内容/顺序/`omitted_diagnostics`/退出码一致 |
| diff 加速（7 次交替，经 `moon run`） | PASS，0.8.0 中位 489.3ms → 修复版 67.0ms（-86.3%，含 `moon run` 启动开销；纯 diff 约 20ms，与上一轮 19.61ms 相当） |
| `GOPROXY=off scripts/check.sh` 完整验收 | 未运行（受限环境无法启动 Go/Python/Node 子进程） |
| `python3 -B -m tests.benchmark_checks` | 未运行（同上） |

复跑命令（需完整工具链）：

~~~sh
. scripts/env.sh
GOPROXY=off scripts/check.sh
python3 -B -m tests.benchmark_checks
python3 benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop --repetitions 7
~~~

## 2026-12-16 · otelprof v0.8.0 复验

macOS arm64，本地 MoonBit 0.1.20261126、Go 1.26.4、Python 3.9.6，通过 NODE_BIN 指定 Node.js v24.22.3。以下结果取代 12 月 15 日记录中的待复跑状态。

| 项目 | 结果 |
| --- | --- |
| `GOPROXY=off scripts/check.sh` | PASS，含格式、Schema、Native 构建、Go 模块验证、打包及独立消费 2 条样本 |
| Native / JS / Wasm-GC / Wasm | PASS，35/35、32/32、32/32、32/32 |
| Python 基准检查 / CLI 集成 | PASS，13/13、22/22 |
| 字段变异 | PASS，64 项语义检出，15 项结构拒绝 |
| 环境回归 | PASS，模拟损坏的 Node 返回 1，项目外调用检查通过，项目根目录 sh、Bash、Zsh 均能加载 moon |
| [基准实测](development/benchmarks.md) | PASS，11 项各 3 次 |

## 2026-12-15 · otelprof v0.8.0 Release Candidate Acceptance

- 验收日期：2026-12-15
- 操作系统：macOS 27.2.1（arm64，Apple M6）
- MoonBit：`moon 0.1.20261126 (ccd306a 2026-11-26)`、`moonc v1.0.0-rc1+3c0520448`
- Go：`go1.26.4 darwin/arm64`
- Python：`3.9.6`
- Node.js：`v24.18.1`（经 `NODE_BIN` 显式提供；本机默认 PATH 无 `node`）
- 构建目标：native、js、wasm-gc、wasm
- 协议版本：OTLP `opentelemetry-proto v1.10.0`（profiles/v1development）

### 实际执行命令与结果

| 检查 | 状态 | 结果 |
| --- | --- | --- |
| `moon fmt --check` | PASS | exit 0 |
| `moon -C examples/consumer fmt --check` | PASS | exit 0 |
| `moon check --target native` | PASS | exit 0 |
| `moon test --target native` | PASS | 35/35 |
| `moon test --target js src` | PASS | 32/32 |
| `moon test --target wasm-gc src` | PASS | 32/32 |
| `moon test --target wasm src` | PASS | 32/32 |
| `moon build --target native --release` | PASS | exit 0 |
| `moon package` | PASS | 产出 `cyz-otelprof-0.8.0.zip` |
| `scripts/check-env.sh`（无 `NODE_BIN`） | PASS | 正确报告 Node 缺失并返回 1 |
| `scripts/check-env.sh`（有 `NODE_BIN`） | PASS | 全部工具可用，返回 0 |
| `GOPROXY=off scripts/check.sh` | BLOCKED | 本轮受限环境未复跑（上一轮 22/22 通过） |
| `python3 -B -m tests.benchmark_checks` | BLOCKED | 本轮未执行 |
| `python3 benchmarks/run.py` | BLOCKED | 本轮未执行（384 帧基准已固化） |

### 单元测试统计

| 目标 | 通过 | 总数 |
| --- | --- | --- |
| Native | 35 | 35 |
| JavaScript | 32 | 32 |
| Wasm-GC | 32 | 32 |
| Wasm | 32 | 32 |

### 集成与 Release 专项检查

| 检查 | 结果 |
| --- | --- |
| CLI/Go 集成验收 | 22/22（上一轮实测） |
| Schema 字段变异 | 79 项：64 语义检出 + 15 结构拒绝（上一轮实测） |
| schema 一致性 / Go 模块完整性 / 打包 / 独立消费 | 通过（上一轮实测） |

### 性能测试结果

本轮未实测（Python 执行受限）。历史本机 Release 中位数（3 次重复）：
96 帧共享栈合并 17.47 ms / 并验证 25.17 ms；384 帧共享栈合并 16.94 ms /
并验证 24.80 ms；40,000 样本 495.89 ms。384 帧基准已固化到
`benchmarks/run.py`（`STACK_DEPTHS = (96, 384)`）。

### 尚未解决的问题

- 本轮在受限环境中完成全部 MoonBit 检查；Go/Python/Node 相关完整验收
  （`scripts/check.sh`、基准、`tests.benchmark_checks`）需在具备 `python3`、
  `go`、`node` 的环境中复跑，统一入口为 `scripts/check.sh`。
- 未提交 Git 提交/推送，未发布 Mooncakes。

---

早期版本保留其验收时的命令。整理后的复跑入口见 [项目结构与维护入口](architecture.md)。

2026-12-07 在 macOS 27.2.1 arm64 上执行。MoonBit `moon 0.1.20261126 (ccd306a)`、`moonc v1.0.0-rc1+3c0520448`，Go 1.26.4，Apple Clang 21.0.0。协议为 [v1.10.0 固定请求](compatibility.md)。

## 实际运行

~~~sh
scripts/check.sh
moon info --target all src
python3 scripts/benchmark.py \
  --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
unzip -t _build/publish/cyz-otelprof-0.1.0.zip
~~~

| 检查 | 结果 |
| --- | --- |
| `moon fmt --check`、独立示例格式检查、`gofmt -l` | 通过 |
| `moon check --target native`、`moon info --target all src` | 通过 |
| `moon test --target native` | 5/5，含语义回读失败不提交目标文件的 CLI 测试 |
| `moon test --target js src`、`--target wasm-gc src`、`--target wasm src` | 核心各 4/4 |
| `moon build --target native --release`、`go build -mod=readonly -trimpath`、`go mod verify` | 通过，Go 输出 `all modules verified` |
| `scripts/acceptance.py` | 16 组全部通过 |
| README 命令 | 在新临时目录执行 inspect、validate、merge、verify，退出码均为 0。历史错绑候选的 validate 为 0，verify 为 1 |
| `moon package`、ZIP 完整性检查、`scripts/consumer-check.sh` | 本地归档通过，独立模块从解包后的库输出 `independent consumer verified 2 samples` |

## 端到端结果

1. `inspect` 展开了 `parse → app` 两帧栈、样本属性、单位和链路。报告保留 `9007199254740993` 与纳秒时间戳原值。
2. Go 生成的单批 Protobuf 经 MoonBit 解码和写回后，独立 Go 扩展快照一致。
3. `parse` 和 `render` 分别保留原批次的函数、资源和作用域属性，公共映射、属性、链路与栈帧复用。四个样本均保留。
4. Collector `Profiles.MergeTo` 与 MoonBit 合并结果经 Go 解码并分别展开后，和原始输入的合并快照一致。MoonBit 独立核验也接受 Go 合并产物。
5. Protobuf 和 ProtoJSON 往返、自动与显式格式、独立验收报告通过。
6. 一条样本改绑到另一条合法调用栈后，`validate` 返回 0。`verify` 返回 1，并指出 `function.name` 从 `parse` 变为 `render`。
7. 历史资源键错绑和正确候选均可解码。错绑候选的 `verify` 返回 1，并定位第二批资源的属性。
8. 少一条、多一条和重复一条同值样本均被发现。把一个不同样本替成重复样本时，同时报告遗漏和重复。
9. 等价的字典重编号与组重排通过。新增空资源组时，严格核验失败，宽松核验通过。
10. 非法索引、零项损坏、必需引用为零、重复属性键、inline/reference 冲突、资源实体引用错误、原始负载字段冲突和值时间数组长度冲突均按预期定位。
11. 合法资源实体引用以及 Profile ID 实际写盘后可由 Collector 读取，其 OTLP/JSON 导出可由 MoonBit 核验。
12. 截断 Protobuf、未知 Protobuf 和 JSON 字段、JSON 别名冲突按预期拒绝。
13. 输入、字典、诊断上限以及读取缺失文件、写入缺少父目录或写到目录的情况产生预期退出码和诊断。
14. 输出回读超限时，无论目标是否已存在，均不会提交临时文件。Native 测试另用结构合法、语义已变的候选验证该分支。
15. 在固定顺序下重复执行三次，四份合并结果字节一致。
16. 随附和现场生成的两份 Go runtime CPU 采样都通过 Go 双向检查，嵌入的原始 pprof 字节完整保留。

## 规模实测

同一台 arm64 macOS 主机向 OS 显示 12 个逻辑 CPU，使用 Native release CLI。每行在三个新进程中运行 `merge --verify --report`，包括读取、合并、写盘、回读和语义核验。耗时是进程墙钟时间中位数，峰值 RSS 是三个进程中的最大值，由 `wait4` 获取。输入为 Protobuf。合成项的重叠率以两个批次额外构造的函数、位置和栈条目为分母，基础样例的字典条目单独复用。

| 数据 | 输入字节 | 样本 | 注入字典重叠率 | 耗时中位数 | 峰值 RSS | 输出字节 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 真实 Go CPU pprof | 4,374 | 27 | 单批 | 6.44 ms | 3.95 MiB | 4,776 |
| 合成 1,000 | 27,726 | 1,000 | 90% | 17.57 ms | 7.33 MiB | 25,622 |
| 合成 10,000 | 279,022 | 10,000 | 10% | 151.69 ms | 45.28 MiB | 278,077 |
| 合成 40,000 | 1,126,224 | 40,000 | 90% | 563.99 ms | 150.61 MiB | 1,053,131 |

## 交付范围与外部状态

本地 Native CLI、源码包、独立消费示例和 GitHub Actions 配置已交付。`compact` 属于独立增强范围。此次端到端验收在 macOS arm64 完成，Linux 和 macOS 的远程工作流尚无运行记录。

工作区没有 Git 仓库或项目远程地址，Mooncakes 发布账户归属尚未确认。`moon package` 报告缺少 `repository` 元数据并成功生成本地归档。远程 CI 执行和发布取决于实际仓库及其发布授权。

ProtoJSON 和 Protobuf 的测试范围见 [兼容说明](compatibility.md)。CLI 对未打包的重复数字字段及未知协议字段返回兼容性诊断。

## 0.1.1 正确性补丁验收

2026-12-07 使用本文件开头所列工具链在 macOS arm64 复测。协议和 Go 互操作版本继续沿用 0.1.0 基线。

~~~sh
python3 scripts/acceptance.py --cli .local/otelprof-0.1.0 --interop _build/bin/otelprof-interop
GOPROXY=off scripts/check.sh
moon info --target all src
unzip -t _build/publish/cyz-otelprof-0.1.1.zip
scripts/consumer-check.sh _build/publish/cyz-otelprof-0.1.1.zip
python3 scripts/benchmark.py --cli .local/otelprof-0.1.0 --interop _build/bin/otelprof-interop
python3 scripts/benchmark.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
~~~

第一条命令使用修改前留存的可执行文件，确认回归断言出现预期失败。独立运行三组新增检查时，0.1.0 在深度 65 的 JSON 返回了 0，在 Profile 重排用例中误报 ID 变化，在参数错误时没有输出 JSON。

| 检查 | 0.1.1 结果 |
| --- | --- |
| 格式、Native 类型检查及 release 构建 | 通过 |
| Native 测试 | 6/6，包含核验失败保留原目标和报告写入失败保留已提交产物 |
| JS、Wasm GC、Wasm 核心测试 | 各 4/4 |
| Go 依赖校验和双向互操作 | 通过，Collector 参考合并与独立 Go 快照对拍一致 |
| CLI 验收 | 19/19，首版 16 组和新增的深度及字节边界、差异配对、报告状态三组均通过 |
| `moon info --target all src` | 通过，公开库接口与 0.1.0 源码包一致 |
| 源码包、ZIP 完整性及独立消费 | 通过，独立模块输出 `independent consumer verified 2 samples` |

### 0.1.1 基准复测

使用同机保存的 0.1.0 二进制及 0.1.1 release 二进制。各行每版运行三个新进程，统一带 `--report`；除注明普通合并的行外均带 `--verify`。耗时为中位数，RSS 为峰值最大值。0.1.0 列是本次重测，早先首版验收数据见上文。

| 数据 | 输入字节 | 样本 | 耗时 0.1.0 → 0.1.1 | 峰值 RSS 0.1.0 → 0.1.1 | 输出字节 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 真实 Go CPU pprof | 4,374 | 27 | 6.80 → 6.47 ms | 3.94 → 3.95 MiB | 4,776 |
| 合成 1,000 | 27,726 | 1,000 | 20.33 → 18.79 ms | 7.34 → 7.36 MiB | 25,622 |
| 合成 10,000 | 279,022 | 10,000 | 161.72 → 160.89 ms | 45.30 → 45.33 MiB | 278,077 |
| 合成 40,000 | 1,126,224 | 40,000 | 609.96 → 609.12 ms | 150.58 → 150.64 MiB | 1,053,131 |
| 共享 96 帧，普通合并 | 46,542 | 2,000 | 15.12 → 17.96 ms | 7.23 → 7.84 MiB | 46,542 |
| 共享 96 帧，带核验合并 | 46,542 | 2,000 | 646.44 → 646.06 ms | 198.25 → 198.28 MiB | 46,542 |

普通合并的共享深栈用例增加 2.84 ms、0.61 MiB。该路径新增了对生成字节的同配置解码检查。带核验合并复用原有临时文件回读，带核验各组未观察到明显回退。

本地源码包为 `_build/publish/cyz-otelprof-0.1.1.zip`。工作区仍无 Git 仓库或远程地址，`moon package` 提示缺少 `repository` 元数据，远程 CI 与 Mooncakes 发布仍待仓库及授权。

## 0.2.0 性能与兼容验收

2026-12-07 使用同一台 macOS arm64 主机及本文件所列工具链验收。`GOPROXY=off scripts/check.sh` 通过格式、类型、Native release 构建、全部 **21 组** CLI/Go 验收、本地打包与独立消费。Native 7/7，JS、Wasm GC、Wasm 核心各 5/5。

- 三种线格式覆盖分段 packed、逐元素 unpacked、线序混合，以及有符号 64 位边界和 fixed64 时间戳。Google Go Protobuf 的标准解码与 Collector 语义快照一致，MoonBit 归一化输出也与同一快照对拍。
- 总字节和样本预算拒绝保留原目标文件。独立 verify 计算候选输入，validate 逐文件执行。诊断字节上限不改变核验失败的退出码。未知 wire 字段仍返回兼容性错误。
- 固定的 Collector pdata v1.71.0 直接解码多片 packed 时间戳时覆盖较早片段。复现实例使用标准 Go Protobuf 解码器拼接片段，再交 Collector 解析语义。MoonBit 对这三种输入自行解码。

### 0.2.0 基准实测

执行 `python3 scripts/benchmark.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop`。各行每版运行三个新进程。表内带核验运行包括提交前回读和报告写入，RSS 为最大值。0.1.1 对照采用本机上节数据。0.2.0 数据来自最终归档在独立目录重建的二进制。

| 数据 | 输入字节 | 样本 | 耗时 0.1.1 → 0.2.0 | 峰值 RSS 0.1.1 → 0.2.0 | 输出字节 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 真实 Go CPU pprof | 4,374 | 27 | 6.47 → 5.29 ms | 3.95 → 3.58 MiB | 4,776 |
| 合成 1,000 | 27,726 | 1,000 | 18.79 → 16.40 ms | 7.36 → 7.08 MiB | 25,622 |
| 合成 10,000 | 279,022 | 10,000 | 160.89 → 133.83 ms | 45.33 → 39.64 MiB | 278,077 |
| 合成 40,000 | 1,126,224 | 40,000 | 609.12 → 501.95 ms | 150.64 → 138.55 MiB | 1,053,131 |
| 共享 96 帧，普通合并 | 46,542 | 2,000 | 17.96 → 17.29 ms | 7.84 → 7.69 MiB | 46,542 |
| 共享 96 帧，带核验合并 | 46,542 | 2,000 | 646.06 → 25.11 ms | 198.28 → 10.36 MiB | 46,542 |

0.2.0 源码归档通过 `unzip -t _build/publish/cyz-otelprof-0.2.0.zip` 和独立消费脚本。当前工作区没有远程发布地址，MoonBit 打包提示缺少 repository 元数据。

## 0.3.0 字典压缩与发布验收

2026-12-07 在同一 macOS arm64 主机完成。保留 0.2.0 的 21 组 CLI/Go 验收，新增独立发布检查。协议仍为 OTLP v1.10.0。

| 检查 | 实测结果 |
| --- | --- |
| `scripts/check-schema.sh` | 固定源重生成结果与提交的 MoonBit schema 一致。临时重命名 proto 字段后差异检查返回 1 |
| 压缩与 Go 解码 | 七张表各删除一个直接或传递不可达的条目，合成 Protobuf 从 767 字节缩到 674 字节。二次压缩逐字节一致，保留空资源、空作用域和两个重复样本，独立核验与 Go 快照均通过 |
| 真采样 | 随附和新采集的 Go heap profile 均经 Collector 解码，嵌入的原始 pprof 字节一致。随附 heap 和 CPU 样例无可移除项，同格式压缩保留原始 9,816 和 4,374 字节 |
| 逐字段变异 | 覆盖固定 schema 的全部 79 个可达字段。64 个结构合法的变异在 Protobuf 和 ProtoJSON 均被语义核验发现，另外 15 个由结构校验拒绝 |
| 全量脚本 | Native 7/7，JS、Wasm GC、Wasm 各 5/5，CLI/Go 21/21，三个独立发布检查通过 |
| 干净目录构建 | 解包源码到没有 `_build` 和 `.mooncakes` 的独立目录，使用新 Go 编译缓存与已有依赖下载缓存。重新执行 `scripts/check.sh`，构建、打包、ZIP 完整性和独立模块调用 `compact` 全部通过 |

0.3.0 重新运行基准脚本。共享 96 帧、2,000 样本的带核验合并耗时 24.32 ms，峰值 RSS 10.33 MiB。40,000 样本为 482.81 ms、138.55 MiB，输出 1,053,131 字节。两者均低于 0.1.1 本机基线。

~~~sh
source .local/env
GOPROXY=off scripts/check.sh
moon info --target all src
unzip -t _build/publish/cyz-otelprof-0.2.0.zip
unzip -t _build/publish/cyz-otelprof-0.3.0.zip
python3 scripts/benchmark.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
~~~

发布验证针对本地归档。工作区没有 Git 仓库或远程地址，外部 CI 和 Mooncakes 发布仍待仓库及授权。

## 赛事交付结构复验

2026-12-07 整理 CLI 源文件、测试、基准和评审入口后复跑 `GOPROXY=off scripts/check.sh`。四个 MoonBit 后端测试、21 组 CLI/Go 验收、三个发布检查及独立下游消费均通过。

`scripts/demo.sh _build/bin/otelprof` 展开了首帧 `parse`、合并并回读核验 4 条样本，并定位到错绑候选的资源属性键。演示压缩删除 1 条孤立字符串，净减 21 字节。`python3 -B benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop --repetitions 1` 验证了迁移后的基准入口。单次运行仅用于检查入口，性能对照采用上节的三次运行结果。

## 0.4.0 语义 diff

本机运行 `scripts/check.sh` 通过。Native 15/15，JS、Wasm GC 和 Wasm 各 12/12。22 组 CLI/Go 验收包括严格和宽松分组、跨格式、双输入预算、重复样本计数、诊断截断，以及同层 Profile 重排后的字段路径。独立发布检查覆盖七表压缩、真实堆采样和 79 个字段变异。消费检查从源码归档提取示例和库，在临时工作区通过公开接口验证两个样本。

0.4.0 的首次验收提交 `2bebd0f` 在 Ubuntu 和 macOS 均通过。对应的本地源码包有 64 个条目，共 123,552 字节，SHA-256 为 `3b938954e264382ef3b44c8da9f49d861f1703ca9e39f5df80e3a1dcdce9c03e`。包含后续文档或测试更新的归档需重新计算校验值。[首次双平台 CI](https://github.com/cloud00726/otelprof/actions/runs/48819856457)

macOS arm64 上运行 `python3 benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop`。各用例运行三次，耗时取中位数，RSS 取最大峰值。

| 用例 | 中位耗时 | 最大峰值 RSS |
| --- | ---: | ---: |
| 2,000 样本、96 帧共享栈，合并并核验 | 24.47 ms | 10.31 MiB |
| 40,000 样本，合并并核验 | 478.85 ms | 138.55 MiB |
| 2,000 样本、共享栈，比较等价输入 | 15.11 ms | 10.17 MiB |
| 2,000 样本、大量差异、极小诊断预算 | 160.94 ms | 11.59 MiB |

大量差异用例输出 0 条详细诊断，完整统计为新增 1,000、删除 1,000。第 22 组覆盖单独重排 Profile、字典重编号、空作用域、等价的作用域拆分，以及两项双输入预算在达标和仅超 1 时的结果。
