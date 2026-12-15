# 开发进度

## 阶段完成情况

### 1. Diff 对称性（完成 ✅）

- `src/verify.mbt`：`pair_unique` 增加「原始多重集合中唯一」的可靠配对检查；
  `compare_records` 为五类配对键预先计算可靠桶。重复身份不再成为 changed 锚点。
- 回归测试 + 1000 组随机性质测试 + CLI 双向冒烟均 `added 1, removed 1, changed 0`。

### 2. Lazy Diagnostics（完成 ✅）

- `Findings::add_lazy` + `Findings::full`；`duplicate/missing/added_record` 与
  `difference`（含完整字典展开）在预算耗尽时跳过。计数与诊断解耦、错误优先、
  `omitted_diagnostics` 精确。

### 3. 分层语义指纹（完成 ✅）

- 原生 SHA-256 + 规范化编码；`sort_containers` 把 `scopeProfiles`/`profiles`/
  `samples` 按多重集合排序，与 verify 的无序语义一致。
- 验证：跨格式一致、采样值变化改变指纹、样本重排后指纹一致。

### 4. 随机性质测试（完成 ✅，2000 组）

- `src/property_wbtest.mbt`：对称 diff（1000）、round-trip（500）、compact 幂等
  （500），共 2000 组种子化用例。

### 5. 版本与消费（完成 ✅）

- `moon.mod` / CLI / README / `examples/consumer` 同步至 0.8.0。

## 重点确认结果

| 项目 | 结果 |
| --- | --- |
| 合法索引错绑精确定位 | ✅ `error added_record after.resource_profiles[1]`，含展开的实际内容 |
| 样本重排后指纹一致 | ✅ `fingerprint([1,2,3]) == fingerprint([3,1,2])` |
| 2000 组随机性质测试 | ✅ 通过 |
| 独立消费示例 0.8.0 | ✅ 已同步 |
| `moon fmt --check` / `check` / `test native` | ✅ 21/21 |
| `moon test wasm-gc` / `wasm` / `build --release` | ✅ 通过 |

## 受环境限制未在本会话执行

- CLI/Go 22 组验收、`benchmarks/run.py`、`scripts/check.sh` 的 Go/Python 部分：
  需要 `python3`、`go`（互操作二进制）与 `node`（js 测试），均不在本会话允许
  清单内或未安装。可在本机 `source .local/env` 后执行
  `scripts/check.sh` 与 `python3 benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop`
  完成 96/384 帧性能与 22 组 CLI/Go 验收的实测。
