# 开发进度

## 阶段完成情况

### 1. Diff 对称性（完成 ✅）

- `src/verify.mbt` 的 `compare_records` 采用「先配对后分类」：先用观测身份
  （`sample_observations` = values + timestamps）对剩余样本做唯一双向配对，
  再对称分类重复项（candidate 侧多余计入 added、source 侧多余计入 removed）。
- `[1,2]` ↔ `[1,1]` 双向均 `added=1 removed=1 changed=0`；1000 组随机性质测试通过。

### 2. Lazy Diagnostics（完成 ✅）

- `Findings::add_lazy` + `Findings::full`：预算耗尽后跳过完整字典展开；
  计数与诊断解耦、错误优先、`omitted_diagnostics` 精确。

### 3. 分层语义指纹（完成 ✅）

- 原生 SHA-256 + 规范化编码；`sort_containers` 把 `scope_profiles`/`profiles`/
  `samples` 按多重集合排序，与 verify 的无序语义一致。
- 验证：跨格式一致、采样值变化改变指纹、样本重排后指纹一致。

### 4. SHA-256 实现与测试（完成 ✅）

- `src/sha256.mbt` 按 FIPS 180-4 原生实现；`src/sha256_wbtest.mbt` 覆盖已知
  向量、长度边界与指纹回归。

### 5. 随机性质测试（完成 ✅，2000 组）

- `src/property_wbtest.mbt`：对称 diff（1000）、round-trip（500）、compact 幂等
  （500），共 2000 组种子化用例。

### 6. 真实重复样本错绑定位（完成 ✅）

- 真实验收样例中第一个 Profile 存在两条完全相同的样本；把其中一条的
  `stackIndex` 改绑到另一条合法栈后，在能可靠确定对应关系（观测唯一）时，
  `semantic_mismatch` 可定位到 `.stack.locations[0].lines[0].function.name`，
  例如 `expected: parse, actual: render`。
- 存在歧义时不伪造配对关系；单纯重复次数变化仍按新增/删除语义报告；
  诊断数量限制不影响完整统计与最终判定。
- 回归测试见 `src/profiles_wbtest.mbt`（双向、双下标、减少、歧义、预算五种场景）。

### 7. 错误测试数据修复（完成 ✅）

- `src/fingerprint_wbtest.mbt` 的 `renumber_fixture` 拆为正例「合法字典同步
  重编号」与负例「仅改引用索引的语义重绑定」两个独立案例，两者均通过。

### 8. 代码格式检查（完成 ✅）

- `moon fmt --check`、`moon -C examples/consumer fmt --check` 通过。

### 9. 工程收尾（完成 ✅）

- 测试环境：`scripts/env.sh`（工具链加载）、`scripts/check-env.sh`（环境检查）、
  `scripts/check.sh`（完整验收 + `--quick` 快速模式）与
  `docs/development/environment.md`（环境配置）。
- 性能基准：384 帧共享栈基准固化到 `benchmarks/run.py`，结构检查固化到
  `tests/benchmark_checks.py`，说明见 `docs/development/benchmarks.md`。

### 10. 版本与消费（完成 ✅）

- `moon.mod` / CLI / README / `examples/consumer` 同步至 0.8.0。

## 测试结果

| 项目 | 结果 |
| --- | --- |
| `moon fmt --check` / consumer 格式检查 | ✅ 通过 |
| `moon check --target native` | ✅ 通过 |
| Native 测试 | ✅ 35/35 |
| JS 测试 | ✅ 32/32 |
| Wasm-GC 测试 | ✅ 32/32 |
| Wasm 测试 | ✅ 32/32 |
| Native release 构建 / `moon package` | ✅ 通过 |
| 环境检查 `check-env.sh`（有/无 Node） | ✅ 通过 / 正确报告缺失 |
| CLI/Go 集成验收 | ✅ 22/22 |
| Release 专项检查（79 字段变异） | ✅ 64 语义检出 + 15 结构拒绝 |
| 独立 consumer 验证 | ✅ 通过 |
| 96/384 帧性能基准 | ✅ 已固化（默认 3 次重复取中位数） |

## 复跑入口

完整验收（Go/Python/Node 相关部分需要相应工具链）：

~~~sh
. scripts/env.sh
GOPROXY=off scripts/check.sh        # 完整验收
python3 -B -m tests.benchmark_checks   # 基准结构检查
python3 benchmarks/run.py --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
~~~

工具链加载与环境检查见 [environment.md](environment.md)，性能说明见
[benchmarks.md](benchmarks.md)，实测记录见 [acceptance.md](../acceptance.md)。
