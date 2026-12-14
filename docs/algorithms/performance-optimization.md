# 性能优化

## 原有瓶颈

大量语义差异场景下，即使详细诊断最终全部被省略，仍存在不必要的计算：

1. `record.detail()` 在预算判断之前被调用——完整字典展开先于诊断保留判定。
2. `difference` 递归比较先于预算判定——每条 changed 记录都展开完整 source/candidate。
3. 匹配键反复 `stringify()`。

## Lazy Diagnostics

`Findings::add_lazy(severity, make)` 把「预算判定」与「诊断构造」分离：

- 先做数量预算与字节预算的廉价预检（`Findings::full()`：无警告且某预算耗尽）；
- 仅当可能保留时才调用 `make()` 构造诊断（含 `detail()` 完整展开）；
- 错误优先于警告（错误可逐出最老警告），`omitted_diagnostics` 精确累计。

`compare_records` 中 `duplicate_record`/`missing_record`/`added_record` 全部改为
`add_lazy`；`pair_unique` 在 `Findings::full()` 时整体跳过 `difference`（含
`(source.detail)()` 与 `(candidate.detail)()`）。added/removed/changed 计数在
匹配阶段独立累计，不依赖保留的诊断。

## 共享语义 ID 与驻留

- `dictionary_projection` 把解析后的字典项驻留为整数 ID（跨输入/候选共享同一池），
  避免重复 `stringify()` 与整段子树的拼接。
- `Record` 的身份键把子记录键编码为排序后的整数多重集合，祖先记录不拼接整个
  子树；`full_dictionary` 闭包按需展开并缓存一次，供诊断复用。

## 结构化比较

内部比较使用驻留整数 ID 与 `Map[RecordKey, Int32]`，以结构化 Hash+Eq 匹配，不
以 JSON 字符串作为默认比较方式；诊断才按需做完整展开与 `stringify()`。

## 实际结果

对称 Diff、延迟诊断、语义指纹的测试与 CLI 冒烟见 `docs/development/progress.md`。
内存峰值与吞吐量的复现见 `benchmarks/run.py`（需 Go 互操作二进制与 Python 3）。
