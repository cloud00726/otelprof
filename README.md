# otelprof

[![CI](https://github.com/cloud00726/otelprof/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/cloud00726/otelprof/actions/workflows/check.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![MoonBit](https://img.shields.io/badge/moonc-1.0.0--rc3%2B-purple)](https://www.moonbitlang.com/download)

**合并 OTLP Profiles 后，字典索引仍然合法，指向的内容却可能变了。** otelprof 是一个 MoonBit 库和 Native CLI，能分别展开源文件和候选文件的字典，核对调用栈、属性、链路与采样数据，并定位发生变化的字段。

[在线 Playground](https://cloud00726.github.io/otelprof/) · [v0.10.1 正式发布](https://github.com/cloud00726/otelprof/releases/tag/v0.10.1) · [四个复现案例](docs/cases.md) · [核心库覆盖率](https://cloud00726.github.io/otelprof/coverage/)

**在线体验（主分支）**　「合并核验」可分别指定源 A、源 B 和候选文件。默认案例展示 `stringTable[8]` 的 `service.name` 如何被错绑到 `stringTable[4]` 的 `app.go`。「语义 Diff」对比任意两份 OTLP 导出，「采样火焰图」可搜索并聚焦 Go CPU 与堆采样中的函数。数据仅在浏览器内处理。[操作与限制](docs/cases.md#playground)

**主分支实测**　把 37 条真实采样中的一条 CPU 记录指向堆调用栈，结构检查仍通过，语义 Diff 精确报告 1 条修改。可[回放或现场采集](docs/cases.md#profile-audit)，也可查阅[算法依据与局限](docs/algorithms/semantic-verification.md)。

在主分支运行 `moon update` 和 `scripts/check.sh` 可复现固定案例。Native 核心库单测覆盖 1,619/1,650 个插桩点（98.12%）。[验收记录](docs/acceptance.md)列出独立枚举与实现变异结果。本页在线演示和新增测试随主分支更新，v0.10.1 标签保留发布时的内容。

![Go CPU 采样检查、错误定位和正确候选核验的 CLI 输出摘要](docs/assets/demo.gif)

> **核心库与 CLI v0.10.1**　下方快速体验使用固定标签。复现新版网页请在主分支执行 `scripts/build-web.sh` 和 `python3 -m http.server --directory _build/site`。指纹校验、标准输入、回归测试和覆盖率结果见[验收记录](docs/acceptance.md)。

## 安装 MoonBit 库

在现有 MoonBit 模块根目录执行以下命令，从 [Mooncakes](https://mooncakes.io/docs/cloud00726/otelprof) 安装。

~~~sh
moon add cloud00726/otelprof
~~~

在使用该库的 `moon.pkg` 中导入 `"cloud00726/otelprof/src" @profiles`。参见[完整调用示例](examples/consumer/main.mbt)。如需命令行工具，请按下文从源码构建。

## 快速体验

准备 [MoonBit](https://www.moonbitlang.com/download)（moonc 1.0.0-rc3 或更高）、Native C 编译器、Python 3 和 POSIX shell。首次运行需联网下载依赖。

~~~sh
git clone --branch v0.10.1 --depth 1 https://github.com/cloud00726/otelprof.git
cd otelprof
. scripts/env.sh
moon update
scripts/demo.sh
~~~

演示会合并 4 条样本并回读核验，再检查一个刻意错绑的候选文件。预期输出节选如下。

~~~text
verify    正确候选返回 0，错绑候选结构合法但核验返回 1
          candidate.resource_profiles[1].resource.attributes[0].key  service.name → app.go
compact   删除 1 条孤立字符串，净节省 21 字节
~~~

这里的 `1` 是脚本预期的错误检测结果。演示成功时脚本自身返回 `0`，临时产物自动清理。

| 目标 | 命令 |
| --- | --- |
| 查看调用栈、检查字典索引和字段约束 | `inspect`、`validate` |
| 合并文件，提交输出前回读核验 | `merge --verify` |
| 独立核验已有合并结果 | `verify` |
| 统计语义变化、生成语义指纹 | `diff --summary`、`fingerprint` |
| 清除不可达的字典项 | `compact` |

[嵌入 MoonBit](#嵌入-moonbit) · [复现验收](#复现验收) · [项目结构与维护入口](docs/architecture.md) · [验收记录](docs/acceptance.md) · [开发环境](docs/development/environment.md) · [性能基准](docs/development/benchmarks.md) · [赛事申报书](docs/contest/项目申报书.md)

## 构建与运行

运行已编译好的 Native CLI（`_build/bin/otelprof`）**不需要** Go、Python 或
Node.js。从源码构建需要 MoonBit 工具链（moonc ≥ 1.0.0-rc3）和 Native C
编译器；编译器可从 [MoonBit 官方安装页](https://www.moonbitlang.com/download)
安装，首次构建需要从 Mooncakes 取得依赖。完整验收（含 Go 互操作、Python 集成
验收与 JS 测试）的依赖见 [开发环境](docs/development/environment.md)。
协议范围见 [兼容说明](docs/compatibility.md)。

项目支持 `.local/` 下的本地工具链，加载脚本是 `scripts/env.sh`（以下命令从项目根目录执行）：

~~~sh
. scripts/env.sh
moon version --all
moon update
moon build --target native --release
mkdir -p _build/bin
install -m 755 _build/native/release/build/cmd/main/main.exe _build/bin/otelprof
export PATH="$PWD/_build/bin:$PATH"
~~~

~~~sh
otelprof inspect fixtures/a.pb --json
otelprof inspect fixtures/a.pb --sample 0/0/0/0
otelprof validate fixtures/a.pb fixtures/b.pb --report validation.json
otelprof merge fixtures/a.pb fixtures/b.pb --output merged.pb --verify --report merge.json
otelprof verify fixtures/a.pb fixtures/b.pb --candidate merged.pb --report verify.json
otelprof compact merged.pb --output compact.pb --report compact.json
otelprof diff fixtures/a.pb fixtures/b.pb --json
otelprof diff fixtures/a.pb fixtures/candidate-stale-resource.json --json
otelprof diff fixtures/a.pb fixtures/candidate-stale-resource.json --max-diagnostic-bytes 1 --json
otelprof fingerprint fixtures/a.pb
otelprof fingerprint fixtures/a.pb --relaxed-groups --json
~~~

- `--sample RESOURCE/SCOPE/PROFILE/SAMPLE` 的四个坐标从零开始。合并报告中的 `output_resource_start` 加上原始资源坐标即可定位对应输出记录，作用域、Profile 和样本坐标可直接沿用。
- 输入自动识别 `.pb`、`.protobuf`、`.json`，其他扩展名按内容判断。`--format pb|json` 指定所有源文件的格式，`--candidate-format pb|json` 单独指定候选格式。混合输入可使用默认的 `auto`。
- `--output-format pb|json` 可覆盖后缀选择。输出路径以 `.json` 结尾时默认生成 ProtoJSON，其他后缀默认生成 Protobuf。
- `verify` 默认保留资源、作用域和 Profile 分组的出现次数，允许同层重排。`--relaxed-groups` 比较带资源及作用域上下文的 Profile 多重集合，允许重新分组并忽略空资源和空作用域。
- `--max-input-bytes` 默认每个文件 64 MiB。自 0.1.1 起，该上限也适用于普通合并和带核验合并的产物。输出超限会在提交前返回 `input_limit` 和退出码 `1`。`--max-dictionary-entries` 默认每份字典各表合计 1,000,000 项，字典上限也检查合并输出。`--max-diagnostics` 默认每份报告保留 200 条。三个选项接受正整数。
- `merge`、`verify`、`diff` 和 `fingerprint` 按命令累计输入，`--max-total-input-bytes` 默认 256 MiB，`--max-samples` 默认 1,000,000 条样本记录。独立 `verify` 把候选算入总限额，`merge --verify` 的自生成候选仍按单文件输出上限检查。`validate` 逐文件完成检查，使用单文件上限。
- `--max-diagnostic-bytes` 默认 1 MiB，按保留诊断对象各自的压缩 JSON UTF-8 字节数合计，报告说明字段及 JSON 缩进不计入。超限诊断记入 `omitted_diagnostics`，退出码仍反映操作结果。
- `merge` 在提交前检查生成字节能否以同一格式和限额解码。`merge --verify` 在目标同目录写入独占临时文件，关闭后重新读回并执行独立语义核验，再原子替换输出路径。

## diff 对比

`diff BEFORE AFTER` 用与 `verify` 相同的独立字典展开比较两个导出，回答四个问题：是否语义等价、有哪些变化、诊断被截断后总数是否仍可信、比较是否在资源预算内完成。

- 判定等价：`diff fixtures/a.pb fixtures/a.pb` 退出 `0`，文本输出 `diff equal`；`--json` 报告 `statistics.equal=true`、`complete=true`，`added/removed/changed` 全为 `0`。
- 列出变化：`diff fixtures/a.pb fixtures/b.pb` 退出 `1`，文本输出 `diff not equal: added 1, removed 1, changed 0`，随后在 stderr 列出可定位的 `missing_record`/`added_record` 差异；`diff fixtures/a.pb fixtures/candidate-stale-resource.json` 报 `added 1`（候选多出一个资源，其属性错绑到 `app.go`）。
- 截断后总数仍可信：`diff fixtures/a.pb fixtures/candidate-stale-resource.json --max-diagnostic-bytes 1 --json` 仍退出 `1`，`statistics.added` 保持 `1`、`diagnostics` 为空、`omitted_diagnostics>=1`。计数在比较过程中累计，不依赖保留的诊断。
- 预算与完成状态：`--max-samples`、`--max-total-input-bytes` 共同约束 BEFORE 与 AFTER，超限退出 `1` 并报 `sample_limit`/`total_input_limit`，`statistics.complete=false`。无法解码、结构非法同样置 `complete=false`，与"已比较且不相等"区分。
- 分组与格式：默认严格分组，`--relaxed-groups` 允许合法重新分组并忽略空资源、空作用域；`--format` 作用于 BEFORE，`--candidate-format` 作用于 AFTER，输入格式自动识别。
- 计数口径：added/removed 按新增或缺失的记录出现次数统计，额外重复计入 added、来源侧多出计入 removed；changed 按可靠配对后发生语义变化的记录计数，同一记录多个字段变化计一次。新增或删除整个组时按该组一处计算，其子记录不重复累计。

## diff 摘要

`--summary`（可选）在比较事件上直接聚合变化最多的分组，按资源的 `service.name`、Profile 标识、可定位的调用栈叶帧和记录层级分别统计 added/removed/changed，默认展示前 10 组，`--top N` 调整数量：

~~~sh
otelprof diff fixtures/a.pb fixtures/b.pb --summary
otelprof diff fixtures/a.pb fixtures/b.pb --summary --top 5 --json
otelprof diff fixtures/a.pb fixtures/b.pb --summary --relaxed-groups --report summary.json
~~~

- 摘要直接消费比较器判定的事件，不反推保留的诊断，极小诊断预算不会影响它。`--top N` 必须与 `--summary` 同用，默认 10，须为正整数。缺少摘要选项时，在读取输入前返回参数错误（退出码 2）。
- 归组规则：缺失 `service.name`、缺失 Profile 标识、缺少符号信息时对应字段省略（等价于 `null`）；重复 Profile 标识按原值归组（比较器已拒绝用重复标识做可靠配对）。新增/删除整个资源、作用域或 Profile 时按该组一处计，不换算成样本数。
- 每组的调用栈只保留叶帧函数名，不复制完整调用栈；聚合内存上界为不同分组数（最坏等于变化记录数）。报告记录 `total_groups` 与截断后 `remaining_groups`，以及被截断分组的 `remaining_added`、`remaining_removed`、`remaining_changed` 出现次数。对 `complete=true` 的比较恒有：已展示分组之和 + 对应 remaining 字段 = `statistics` 中的全局 added/removed/changed，且 `groups.length + remaining_groups = total_groups`。`complete=false` 时摘要标记为不完整，不展示为完整结果。
- 默认 diff 行为不变：`summary` 字段仅在启用 `--summary` 时出现。

`--top` 截断示例（`a.pb` 的两个资源各为一组，只展示一组）：

~~~sh
otelprof diff fixtures/a.pb fixtures/b.pb --summary --top 1 --json
~~~

~~~json
"summary": {
  "top": 1,
  "complete": true,
  "total_groups": 2,
  "remaining_groups": 1,
  "remaining_added": 1,
  "remaining_removed": 0,
  "remaining_changed": 0,
  "groups": [
    { "service_name": "svc-parse", "level": "resource",
      "added": 0, "removed": 1, "changed": 0 }
  ]
}
~~~

## 标准输入

七个命令的输入位置都支持 `-`，包括 `verify --candidate -`。候选文件和源文件合计只能使用一次标准输入。

~~~sh
cat fixtures/a.pb | otelprof fingerprint - --format pb
cat fixtures/a.pb | otelprof diff - fixtures/b.pb --summary --json
~~~

每次调用最多消费一次标准输入，出现两个 `-` 时在读取前返回参数错误。`--format` 作用于 diff 的 BEFORE，`--candidate-format` 作用于 AFTER；`-` 无扩展名时按内容自动识别格式。读取采用分块限额，与文件输入共用 `--max-input-bytes` 与累计预算。

## 语义指纹

`fingerprint INPUT` 计算独立于字典排列、索引编号和编码格式的分层语义指纹。它先把每张字典完全解析成内容，再把同层记录排序为多重集合，规范化编码后做 SHA-256：

~~~sh
otelprof fingerprint fixtures/a.pb
# Algorithm: SHA-256
# Fingerprint version: 1
# Grouping: strict
# Resources: 1
# Profiles: 1
# Samples: N
# Semantic fingerprint: <64 hex chars>
otelprof fingerprint fixtures/a.pb --relaxed-groups
~~~

- 相同输入重复计算得到相同指纹；Protobuf 与 ProtoJSON 语义相同时指纹一致；字典重编号、合法同层重排、字典无损压缩后指纹不变。
- 采样值、调用栈顺序、属性语义绑定等任何语义变化都会改变指纹。
- 指纹是便宜的判异预言：绝对等价仍由 `verify` 的结构化核验保证，不因哈希碰撞产生错误等价判定。
- CLI 先校验结构与字典预算。校验失败时 CLI 返回 1，报告中没有 digest，即使所有诊断被截断也不会输出指纹。
- 库接口 `let (digest, validation) = @profiles.fingerprint_checked(request)` 在失败时返回 `None` 和诊断。兼容入口 `@profiles.fingerprint(request)` 对非法数据返回空字符串；不要将两个空字符串视为语义等价。

## 字典压缩

`compact INPUT --output FILE` 从资源、作用域、Profile 和样本出发，保留直接及传递可达的字典项，按原顺序重编号。它保留七张字典的零项、所有分组和每条重复样本。支持 Protobuf 与 ProtoJSON 间的格式转换。输入和输出格式相同且没有孤立项时，保留逐字节相同的输入。每次压缩都在原子提交前回读实际输出，再与原输入做严格语义核验。

报告的 `statistics.dictionary_removed` 提供每张表的删除条数。`input_bytes`、`output_bytes` 和 `saved_bytes` 记录实际输入、输出和差值。格式转换或重新编码时，`saved_bytes` 可能为负值。

## 退出码与报告

| 退出码 | 含义 | 诊断示例 |
| --- | --- | --- |
| 0 | 操作成功，可能有字典警告 | `orphan_dictionary_item`、`duplicate_dictionary_item` |
| 1 | 结构不合法或语义不等价 | `index_out_of_range`、`invalid_sentinel`、`semantic_mismatch`、`missing_record`、`duplicate_record` |
| 2 | 参数、文件 I/O 或格式兼容性失败 | `file_io`、`unknown_field` |

`--json` 将报告写到标准输出，`--report FILE` 将相同结构保存为文件，两者可同时使用。诊断文本写到标准错误。报告版本为 `1`，记录协议基线、操作、状态、输入和候选或输出文件、统计及诊断。64 位整数以十进制字符串表示。结构诊断指向源字段，语义诊断还会标出可配对的源和候选位置及展开值。

0.1.1 报告新增可选的 `stages` 对象。每个状态描述本次调用。

| 字段 | 取值 |
| --- | --- |
| `verification` | `not_requested`、`skipped`、`passed`、`failed` |
| `output` | `not_requested`、`skipped`、`committed`、`failed` |
| `report` | `not_requested`、`skipped`、`written`、`failed` |

参数错误仍返回 `2`，带 `--json` 时 stdout 也会输出报告，且解析失败不会创建报告文件。报告目标预检失败时跳过操作。若报告在产物提交后才写入失败，命令仍返回 `2`，stdout JSON 会保留 `output=committed`，并给出 `report=failed`。

下面的候选将第二批资源属性绑到另一条合法的字符串引用，`validate` 成功，`verify` 返回 `1`。

~~~sh
otelprof validate fixtures/candidate-stale-resource.json
otelprof verify fixtures/a.pb fixtures/b.pb \
  --candidate fixtures/candidate-stale-resource.json --json
~~~

## 嵌入 MoonBit

下游模块声明依赖 `cloud00726/otelprof@0.10.1`，包中使用 `import { "cloud00726/otelprof/src" @profiles }`。本地消费可在同一 `moon.work` 中引用解包后的库。[独立示例](examples/consumer) 通过公开 API 读取、合并、压缩、编码、重新解码、核验并对比。

~~~moonbit
let a = @profiles.decode(bytes_a, Protobuf)
let b = @profiles.decode(bytes_b, ProtoJson)
let merged = @profiles.merge([a, b])
guard merged.request is Some(request) else {
  // merged.validation.diagnostics reports the failing input paths.
  abort("invalid profiles")
}
let compacted = @profiles.compact(request)
let body = @profiles.encode(compacted.request.unwrap(), Protobuf)
let candidate = @profiles.decode(body, Protobuf)
let verified = @profiles.verify_merge([a, b], candidate)
guard verified.valid else { abort("merged output changed meaning") }
let compared = @profiles.diff(request, candidate)
guard compared.equal && compared.complete else {
  abort(
    "compacted output differs: added \{compared.added}, removed \{compared.removed}, changed \{compared.changed}",
  )
}
~~~

核心以 `Bytes`、`Export` 和 `Limits` 为输入。`decode` 检查输入大小及编解码兼容性。`validate` 返回可收集的结构诊断，其他三个入口也执行结构检查。

## 复现验收

请关闭 Python 优化模式（移除 `-O`、`-OO` 及 `PYTHONOPTIMIZE`）。完整验收需要 Go、Python 3 和 Node.js（JS 后端测试）。先检查环境，再执行验收：

~~~sh
. scripts/env.sh
scripts/check-env.sh       # 报告缺失依赖（缺失时返回非零）
scripts/check.sh
~~~

`scripts/check.sh` 依次执行环境检查、schema 一致性、格式、四个后端测试、Native
构建、Go 互操作、23 组 CLI/Go 验收、79 字段变异、基准结构检查、打包与独立消费
验证。完整验收也会检查文档版本及 MoonBit JS 演示。运行 `scripts/coverage.sh` 单独生成 Native 核心库覆盖率报告，入口为 `_build/coverage/html/index.html`。快速模式（保留全部 MoonBit 检查，跳过 Go/Python/打包/消费）：

~~~sh
scripts/check.sh --quick
~~~

性能基准（默认 96 帧与 384 帧共享调用栈，3 次重复取中位数）：

~~~sh
python3 benchmarks/run.py \
  --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
python3 -B -m tests.benchmark_checks   # 基准结构检查
~~~

实际结果及测量条件见 [验收记录](docs/acceptance.md)，性能说明见
[性能基准](docs/development/benchmarks.md)。Go 样例生成器和采样转换器在
[interop/go](interop/go)，样例来源及再生成命令在 [fixtures](fixtures/README.md)。

许可证为 [Apache-2.0](LICENSE)。上游来源见 [第三方说明](docs/third-party.md)。
