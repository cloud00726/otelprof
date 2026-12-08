# OTLP Profiles 合并与语义核验库实施方案

## 给执行本方案的 Codex

在当前 MoonBit 项目工作区实现一个可嵌入的纯 MoonBit 核心库和一个可接入 CI 的 Native CLI。项目用于检查、合并和核验 OTLP Profiles 导出文件。完成条件是交付可运行代码、独立消费示例、自动化测试、跨语言互操作证据和使用文档。直接按下文的依赖顺序实施，持续运行验证，并在交付时提交实际结果。

项目的主要价值是发现**文件能解码、索引也在合法范围内，但调用栈、属性或采样值已经改变**的问题。以 OpenTelemetry Collector 的 Go `pdata/pprofile` 作为独立互操作基准，复用 MoonBit 生态的协议类型和编解码能力，把自研工作集中在引用校验、字典重映射、语义核验与诊断。 [官方 Go 合并 API](https://pkg.go.dev/go.opentelemetry.io/collector/pdata/pprofile#Profiles.MergeTo) · [MoonBit Profiles 公共接口](https://github.com/moonbit-community/opentelemetry.mbt/blob/main/protocol/profiles/v1development/pkg.generated.mbti#L201-L250)

## 1. 首版交付范围

目标用户是维护 MoonBit 遥测工具、编写 OTLP 导出转换器，或在 CI 中检查性能采样是否被转换过程破坏的工程师。首版以本地文件为入口，处理固定版本的 `ExportProfilesServiceRequest`，支持 Protobuf 二进制文件和该版本对应的 ProtoJSON 文件。CLI 输出文本诊断和带版本号的机器可读 JSON 报告。 [Profiles 规范状态](https://opentelemetry.io/docs/specs/otel/profiles/) · [MoonBit 导出请求接口](https://github.com/moonbit-community/opentelemetry.mbt/blob/main/protocol/collector/profiles/v1development/pkg.generated.mbti#L39-L53)

| 必交能力 | 库接口名称 | 用户得到的结果 |
| --- | --- | --- |
| 检查内容 | `inspect` | 资源、作用域、Profile、样本和字典表的统计，可展开指定样本的调用栈和属性 |
| 校验结构 | `validate` | 字段路径明确的错误和警告，包括非法索引、哨兵错误及互相矛盾的字段 |
| 合并文件 | `merge` | 一份新 OTLP Profiles 文件，来源批次和样本可追溯，等价字典项共享同一个索引 |
| 独立核验 | `verify_merge` | 对任意候选合并文件检查语义，报告错绑、遗漏、重复或新增，并给出预期值与实际值 |

`compact` 是首版核心通过后可以独立交付的增强功能。它沿资源、作用域、Profile 和样本的引用收集可达项，删除未引用的字典项并重新编号。输出须用同一核验器证明语义等价，并报告压缩前后的实测字节数。首版完成判定以四项必交能力为准。

## 2. 实施起点与版本基线

- 检查工作区现状、`AGENTS.md`、已有文件和本地工具链。优先复用工作区已有实现与用户配置。缺少 `moon` 时按官方安装方式准备可用工具链，并以 `moon version --all` 留存版本证据。 [MoonBit 工具链与 CLI 文档](https://docs.moonbitlang.com/en/stable/tutorial/cli-quickstart.html)
- 建立 `docs/compatibility.md`。记录实际验证的 MoonBit 工具链、MoonBit 编解码依赖、OTLP proto 版本或提交、Go `pdata/pprofile` 版本和输入格式。用发布包或可追溯的源码提交固定依赖。若发布版本的类型与选定 proto 不一致，先选定能够互操作的组合，再冻结首版字段范围。 [OpenTelemetry Profiles proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/profiles/v1development/profiles.proto)
- 优先完成一条端到端探针。Go 生成带资源属性、作用域属性和真实调用栈引用的 Protobuf；MoonBit 解码后重新编码；Go 再解码并比较还原出的语义。追加一份真实采样导出或由公开采样器生成的样例，记录生成命令和来源。探针通过后再扩大功能。
- 为选定版本建立字段与引用清单。逐项确认编解码器能表示资源、作用域、Profile、样本、所有现存字典表、属性、内联值和对应引用。对 ProtoJSON 与 Protobuf 分别确认未知字段策略。若现有编解码器会静默丢弃无法安全处理的字段，转换入口需在解码前识别并拒绝，或将该格式明确限制为已通过该检查的输入子集。

## 3. 代码组织与实现契约

以下目录是建议职责划分。执行时可合并很小的包，保留测试与运行时边界即可。

```text
moon.mod
src/                     MoonBit 库与协议适配
cmd/main/                Native CLI 和文件读写
examples/consumer/       独立的 MoonBit 下游调用示例
fixtures/                可重建的输入、候选输出及预期诊断
interop/go/              生成样例、运行 Go 参考合并和输出语义对照
docs/                    兼容矩阵、设计说明与验收记录
```

### 校验与展开

- 按固定 proto 维护引用清单。检查每个适用字典表的零项、必需引用与可空引用、负值或越界索引、字段冲突及规范规定的属性键唯一性。按字段判断索引 `0` 的含义。字典中可合法存在的重复项或孤立项作为警告处理。
- 处理资源与作用域的直接属性、`key_strindex`、字符串值引用、嵌套数组和键值结构。逐项确定采样栈、位置、函数、映射、属性、单位及关联链路如何解引用。将诊断定位到形如 `input[1].resource_profiles[0].scope_profiles[0]...` 的路径。 [Profiles 字典定义](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/profiles/v1development/profiles.proto#L104-L197) · [OTLP 通用属性定义](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/common/v1/common.proto#L25-L101)
- 提供可配置的输入大小、字典条目和诊断条数限制。遇到损坏或超限输入返回结构化诊断。核心接收数据值和配置，文件与进程操作留在 CLI 和测试宿主。

### 合并

- 校验输入后创建独立输出。按字典表的实际依赖顺序处理记录，为每份输入维护各表的旧索引到新索引映射。把条目引用映射到目标字典后，再按规范的内容等价规则去重。采用哈希索引提速时，用结构相等最终确认，避免哈希碰撞导致误合并。
- 按输入顺序追加资源、作用域、Profile 和样本，保留记录出现次数、栈帧顺序、采样值与时间等数据。固定输入顺序下获得稳定条目顺序，同一输入重复运行得到一致输出。输出统计包含输入批次、各表合并前后条目数和样本数。
- 输出再次走结构校验。CLI 写入时，先在目标目录写临时文件。启用 `--verify` 时，重新读取并解码实际写下的字节，再进行独立语义核验。全部通过后提交目标文件。

### 独立语义核验

- `verify_merge` 直接读取原始输入和候选输出。核验器从各自字典展开语义，独立于合并器产生的索引映射。构造带资源及作用域上下文的规范化记录，比较完整 Profile 元数据、样本值、时间、单位、属性、链路标识和有序调用栈。
- 允许等价字典重新编号和传输层记录重排。按所选兼容策略比较记录多重集合，保留重复样本的计数、属性数组顺序和其他具有顺序语义的字段。将字段缺省、零值、空数组、数值边界和浮点特殊值的比较策略固定到测试与兼容文档中。严格的保留模式应能检查资源和作用域分组是否仍存在。
- 对差异输出错误码、对应来源、候选位置、预期值和实际值。无法配对的记录用遗漏或新增诊断呈现。按稳定顺序报告，覆盖两个独立失败面，即输入结构非法和输入输出语义不等价。

## 4. CLI 合约

以下是完成实现后要求能够运行的示例。命令名采用 `otelprof`，可执行路径与构建方式在 README 中写实。

```bash
otelprof inspect fixtures/a.pb --json
otelprof validate fixtures/a.pb fixtures/b.pb --report validation.json
otelprof merge fixtures/a.pb fixtures/b.pb --output merged.pb --verify --report merge.json
otelprof verify fixtures/a.pb fixtures/b.pb --candidate merged.pb --report verify.json
```

- 退出码 `0` 表示操作成功，`1` 表示输入结构不合法或语义比较失败，`2` 表示参数、文件 I/O 或格式兼容性失败。每次状态都提供可定位的诊断。
- JSON 报告包含报告版本、协议基线、操作名、状态、输入和输出标识、字典与样本统计、结构化诊断。报告中的大整数使用保真表示；文本诊断与机器报告保持独立输出，便于 CI 消费。
- 核心需要可通过 CLI 和库入口分别验证。JSON 与 Protobuf 格式选择写入帮助文档，自动识别无法确定时提供显式选项。

## 5. 必须实现的验收用例

| 用例 | 预期结果 |
| --- | --- |
| 两份独立字典，索引相同但含义不同 | 两份输入的索引 `1` 分别代表 `parse` 和 `render`。合并并重新解码后，两组样本保留各自函数、栈帧和属性。重复通用字典项被复用 |
| 索引合法，语义已变 | 构造结构合法的候选，让一个样本引用另一条真实调用栈。`validate` 通过，`verify` 以退出码 `1` 指出具体差异 |
| 资源与作用域属性的序列化往返 | 两批字符串表顺序不同。合并并实际写盘后重新读取，资源与作用域属性键和值保持正确，同时覆盖嵌套字符串引用与单位 |
| 样本少一条或多一份 | 对语义值相同的重复样本增删一条，核验器发现记录次数变化。补充等价字典重新编号仍能通过的正例 |
| 双向 Go 互操作 | Go 产生 OTLP 文件，MoonBit 可处理；MoonBit 输出由 Go 可解码。Go 官方合并结果与 MoonBit 合并结果以独立还原的语义对拍 |
| 损坏、超限、失败写入 | 截断 Protobuf、非法引用、引用字段冲突、超限输入及不可写路径分别得到可预期诊断。核验失败时最终路径读不到半成品 |
| 稳定性与规模 | 固定输入反复运行生成相同输出。构造多种输入规模和字典重叠率，记录实测耗时、峰值内存、输出大小及测量条件 |

历史资源属性错位以 OpenTelemetry 已修复的问题为参考。保留一份有问题的候选文件和一份正确候选，建立同一核验入口下的正负对照。基准记录区分真实采样文件与合成数据，注明版本、后端、输入字节数、样本数和字典重叠率。 [官方问题 #15084](https://github.com/open-telemetry/opentelemetry-collector/issues/15084) · [修复 PR](https://github.com/open-telemetry/opentelemetry-collector/pull/15134)

## 6. 执行顺序与完成判定

1. **建立基线。** 检查工作区与工具链，锁定依赖，跑通互操作探针，记录协议与字段清单。遇到接口差异时按探针结果调整依赖或适配层。
2. **实现核心。** 先完成校验和语义展开，再实现合并与独立核验。每新增一类引用，用至少一个会因遗漏重映射而失败的测试覆盖。
3. **接通正常入口。** 实现四条 CLI 命令和独立消费示例，在临时目录复跑从读取、合并、写出到重新核验的完整流程。
4. **完成互操作与基准。** 用 Go 参考实现做交叉解码和语义对照，运行历史回归及边界用例。将真实命令、输出和结果写入 `docs/acceptance.md`。基准表填实测数据，记录尚待验证的后端或格式。
5. **准备交付。** README 记录安装、四条命令、库调用示例、适用版本、诊断含义和复现方法。添加开源许可证、第三方来源说明、CI 和可发布包所需元数据。执行格式检查、类型检查、构建、测试、验收脚本及本地打包与独立消费验证。远程发布以可用仓库及现有授权为准。 [十二月赛验收要求](https://github.com/moonbitlang/Hackathon2026/blob/main/src/App.tsx#L206-L230)

四项必交能力通过验收表、本地交付件可运行、README 命令可复现时，实施任务才算完成。最终交付说明列出文件位置、实际运行的验证及结果、适用协议版本、已实现的增强项、仍受外部依赖限制的工作和具体原因。
