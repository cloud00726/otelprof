# 兼容基线

| 组件 | 固定版本或实测值 |
| --- | --- |
| OTLP | `opentelemetry-proto v1.10.0`，提交 `ca839c51f706f5d53bfb46f06c3e90c3af3a52c6` |
| 请求 | `opentelemetry.proto.collector.profiles.v1development.ExportProfilesServiceRequest` |
| MoonBit | `moon 0.1.20261218 (6ec65ea)`，`moonc v1.0.0-rc3+59b6157b9`，`moonrun 0.1.20261218 (6ec65ea)` |
| MoonBit 依赖 | `moonbit-community/opentelemetry@0.2.0`，`moonbitlang/protobuf@0.2.0`，`moonbitlang/async@0.22.11` |
| Go | `go1.26.4 darwin/arm64`，`go.opentelemetry.io/collector/pdata/pprofile v0.165.0`，`pdata v1.71.0` |
| 采样器 | Go `runtime/pprof`，解析器 `github.com/google/pprof v0.0.0-20261202234627-4b15199a2382` |

Collector 的 `ProtoMarshaler` 和 `ProtoUnmarshaler` 使用 `ProfilesData`。固定协议中它与导出请求都用字段 `1` 存放 `resource_profiles`，字段 `2` 存放 `dictionary`，两套编解码器已对这两个字段互操作。Go 参考合并以第一份解码后的批次为目标，再对后续源调用 `Profiles.MergeTo`，使目标含有规范要求的七个零项。Go 比对工具从 Collector 重新解码得到的 JSON 独立展开引用。

[固定版本 proto](https://github.com/open-telemetry/opentelemetry-proto/tree/ca839c51f706f5d53bfb46f06c3e90c3af3a52c6/opentelemetry/proto) · [MoonBit 编解码包](https://mooncakes.io/docs/moonbit-community/opentelemetry%400.2.0) · [Collector Profiles API](https://pkg.go.dev/go.opentelemetry.io/collector/pdata/pprofile@v0.165.0)

## 字段与引用

[src/schema.mbt](../src/schema.mbt) 记录从请求可达的消息字段编号、两种 JSON 拼写、类型及重复标记。可从固定提交重新生成。

~~~sh
python3 scripts/schema.py /path/to/opentelemetry-proto > src/schema.mbt
moon fmt src
~~~

| 字段位置 | 解析与校验 |
| --- | --- |
| 请求、ResourceProfiles、ScopeProfiles | 资源和作用域对象、所属组、各自 `schema_url`。严格模式保留出现次数与父子分组 |
| Resource 和 InstrumentationScope | 直接属性、丢弃计数、作用域名称和版本。资源 `entity_refs` 的 `id_keys` 和 `description_keys` 必须能在该资源的属性中找到 |
| KeyValue、AnyValue 及容器 | `key` 为非空时与非零 `key_strindex` 互斥。键和值引用指向字符串表。AnyValue 支持内联字符串、布尔、整数、浮点、字节、数组、键值列表、引用字符串及空值 |
| Profile | 展开采样类型、周期类型、单位和属性引用。保留时间、时长、周期、ID、丢弃计数和原始负载。原始负载格式与字节同时存在或缺省 |
| Sample | `stack_index` 指向非零 Stack，`attribute_indices` 指向非零属性，`link_index` 为零时没有链路。至少一个值或时间戳，同时出现时长度相同，顺序保留 |
| 字符串与属性字典 | 字符串零项为空字符串，属性键为非空字符串，属性单位为零时缺省。引用属性、直接属性和嵌套键值集合中的解析后键必须唯一 |
| Mapping | 保留起始和结束地址、偏移。文件名为可空字符串引用，属性为非零属性引用 |
| Function 与 Line | 函数名、系统名和文件名可为空，行必须引用非零函数。保留行、列及函数起始行 |
| Location | `mapping_index = 0` 表示无映射。保留地址、有序内联行和属性 |
| Stack | 保留从叶帧到调用者的非零位置索引顺序 |
| Link | 保留非零 16 字节 trace ID、8 字节 span ID。零项接受空 ID 或对应尺寸的全零字节 |

包含组或字典数据的请求须有全部七个表的零项。空请求允许无字典。递归内容相等的重复项和从请求组不可达的孤立项按警告处理。

## 输入边界

- Protobuf 先检查字段、wire type、UTF-8、oneof 冲突、截断和整数编码，再交给 MoonBit 发布包。未知字段和重复 singular 字段返回兼容性诊断。支持 packed、unpacked 及按线序交错的重复数字字段，并保留各字段元素次序。包含 unpacked 元素时，适配层将该元素改写为单元素 packed 片段。
- ProtoJSON 接受 camelCase 或 proto 原名、标准及 URL-safe base64、引号内外的精确整型、得到整数的十进制和指数表示，以及浮点特殊值。Collector OTLP/JSON 的定长十六进制 ID 也可读取，输出使用 ProtoJSON base64。未知字段、同名重复键和字段别名冲突均拒绝。字段的 `null` 按缺省处理，数组里的 `null` 元素无效。
- 0.1.1 的 Protobuf 与 ProtoJSON 共用消息深度上限 64。导出请求根消息深度为 0，每进入一个嵌入消息加 1。重复字段中的每个消息同样加 1，JSON 数组容器和 packed 标量列表不单独增加消息深度。ProtoJSON 解析器另有 128 层容器上限。
- CLI 的 `--max-input-bytes` 也约束合并产物。普通合并对生成字节执行解码检查，带核验合并对落盘临时文件执行回读和独立语义核验。超限时返回 `input_limit`。字典条目及诊断条数的限额仍可配置，报告优先保留错误。
- 发布包的 `AnyValue.from_json` 会按值形状尝试 oneof，字节也需要单独归一。适配层使用 protobuf 库的原语按明确的 JSON 字段名构造消息，并复用发布包的 Protobuf 类型与读写实现。

## 等价判定

语义展开忽略字典编号以及未引用项。严格模式比较完整的资源、作用域、Profile 和样本树，各同层允许重排，每个记录的出现次数参与比较。宽松模式比较仍带完整资源、作用域上下文的 Profile 记录。比较包括全部 Profile 元数据、带顺序的调用栈、采样值、时间戳、单位、属性和链路。

按键表示的属性集合及嵌套键值列表允许重排。AnyValue 数组、栈帧、内联行、采样值和时间数组保留顺序。空重复字段与缺省等价，默认标量按 proto3 归一。发布包归一缺省嵌套消息与零值消息，AnyValue 的 oneof 仍区分空值、类型化零值和空容器。引用字符串与同值的内联字符串等价。

64 位整数按十进制原值比较。浮点 NaN 统一比较，NaN 位级负载不参与判定。正负零和正负无穷分别保留。等价性由完整记录的多重集合决定。差异诊断先配对完整记录，之后优先使用在各自原始同层集合内唯一的非空 Profile ID。再按唯一的相同元数据、相同子记录集合或样本观测上下文配对。歧义项按遗漏、新增或重复报告。

## 0.2.0 核验与 Go 对拍

核验在独立解析各文件引用后，为字典条目共享稳定的语义 ID。驻留键采用完整的规范化字段与依赖 ID，匹配由键相等决定。正常核验的样本直接比较语义引用，报告差异时才展开完整栈和属性。Protobuf 输出继续使用 packed 编码。

固定的 Collector pdata v1.71.0 直接读取多个 packed 时间戳片段时，会覆盖较早片段。线格式对拍用 Google Go Protobuf v1.36.12 的反射解码器先解释并合并重复数字，再由 Collector 产生展开快照。三个输入编码均和 MoonBit 结果对拍，MoonBit 重写后的标准 packed 输出还直接交由 Collector 解码。

## 0.3.0 字典压缩

`compact` 从原始导出分组遍历直接和传递字典引用。在各表内稳定保留哨兵和可达项，重编号后保留原始资源、作用域、Profile、样本出现顺序及重复计数。空请求和没有孤立项的请求可直接返回原值。库返回每张表的删除量，CLI 在格式相同且没有孤立项时沿用输入字节。无论是否改写字典，CLI 都使用严格独立核验器回读实际落盘的字节并核验后提交。

固定协议所需的四个上游 proto 文件位于 [third_party/opentelemetry-proto](../third_party/opentelemetry-proto)，与基线提交同步。运行 `scripts/check-schema.sh` 重新生成、格式化并核对 `src/schema.mbt`。发布检查从相同基线枚举所有可达字段，并对覆盖用例逐一变异。

## 0.4.0 diff

`diff` 与 `verify` 共用同一条语义展开、共享字典和记录配对路径，对同一对有效输入和同一分组模式给出相同等价判定。`verify` 的公开接口与报告行为不变，验证路径不承担 diff 才需要的计数分配。

- 计数在比较过程中累计，与诊断保留限额无关。added/removed 按比较层级中新增或缺失的记录出现次数统计：候选额外出现的重复记录计入 added，来源多出而候选缺失的重复记录计入 removed。changed 按可靠配对后发生语义变化的记录计数，同一记录多个字段变化计一次并产生多条字段诊断；父分组与子记录因各自字段变化分别归属，不重复累计。新增或删除整个组时按该组一处计算：例如候选多出整个资源组，added 计 `1`，其作用域、Profile 和样本不另行计数。
- 完成保证：结构合法且比较完成时，`equal=true` 当且仅当三项计数全为 `0`；`equal=false` 时至少一项大于 `0`。交换 BEFORE 与 AFTER，added 与 removed 互换；身份明确的成对修改中 changed 保持一致。无可靠身份的等量替换按删除与新增归因，不人为构造"修改"。
- 无法解码、结构非法或超出资源预算时比较未完成，报告以 `statistics.complete=false` 标记，此时不输出有确定含义的 `equal` 与计数。`--max-samples` 与 `--max-total-input-bytes` 共同约束 BEFORE 与 AFTER（同一路径出现两次按两个逻辑输入计算），同时分别受单文件上限约束。
- CLI 的 `--candidate-format` 在 diff 中作用于 AFTER，`--format` 作用于 BEFORE；`--relaxed-groups` 语义与 verify 一致。
## v0.10.1 输入约定

七项 CLI 操作合计允许一个标准输入，包括候选参数。重复输入和未启用摘要的 `--top` 都在读取前返回 2。指纹命令校验结构、字典和资源上限，结构或预算错误返回 1。

## 0.9.0 diff 摘要、标准输入与性能（历史）

- `--summary` / `--top N`：在比较器判定的事件上直接聚合（不反推保留的诊断），按资源 `service.name`、Profile 标识、可定位的叶帧调用栈和记录层级分别统计 added/removed/changed。仅启用摘要时 JSON 报告才出现 `statistics.summary`，默认 diff 输出保持不变。`--top` 默认 10、须为正整数，报告记录 `total_groups`、截断后的 `remaining_groups`，以及被截断分组的 `remaining_added` / `remaining_removed` / `remaining_changed`（对 `complete=true` 恒满足「已展示之和 + remaining = 全局计数」）。
- `-` 标准输入：`inspect` / `validate` / `fingerprint` / `diff` 的输入位置支持 `-`，每次调用最多消费一次标准输入，出现两个 `-` 在读取前返回参数错误（退出码 2）。复用已有格式识别、解码、校验与报告逻辑，diff 的 BEFORE/AFTER 继续分别遵循 `--format` 与 `--candidate-format`，读取采用分块限额并纳入 `--max-input-bytes` 与累计预算。
- 性能与诊断预算兼容：延迟诊断在极小预算下按「骨架（无完整字典展开）是否放得下」做预检，骨架放不下才跳过昂贵的 `enrich`；这既保住加速（目标用例 `diff_different_tiny_budget` 中位耗时下降约 87%，本机同工具链、双方 release、各 7 次交替实测），又不改变 0.8.0 的保留语义——长诊断被拒绝后，后续放得下的短诊断仍会被保留，与 0.8.0 在同一输入同一预算下的保留内容、顺序、`omitted_diagnostics` 和退出码一致。
- 兼容约束保持：OTLP v1.10.0 基线、0.8.0 公开 API、已有退出码、报告 v1 字段含义、严格/宽松分组语义、原子输出与回读核验、fingerprint v1 输出均不变。