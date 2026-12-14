# 开发进度

## 阶段完成情况

### 1. Diff 对称性（完成 ✅）

- `src/verify.mbt`：`pair_unique` 增加「原始多重集合中唯一」的可靠配对检查；
  `compare_records` 为 `profile_identity`/`values`/`child_identity`/
  `sample_observations`/`sample_context` 预先计算可靠桶。重复身份不再成为
  changed 配对锚点，两侧分类完全对称。
- 回归测试 `diff is symmetric for duplicate samples` + 200 组随机性质测试。
- CLI 验证：`diff fixtures/a.pb fixtures/b.pb` 与反向均 `added 1, removed 1, changed 0`。

### 2. Lazy Diagnostics（完成 ✅）

- `src/types.mbt`：`Findings::add_lazy(severity, make)` + `Findings::full()`。
- `src/verify.mbt`：`duplicate_record`/`missing_record`/`added_record` 改用
  `add_lazy`；`pair_unique` 中 `difference`（含完整字典展开）在预算耗尽时整体
  跳过。计数与诊断解耦、错误优先、`omitted_diagnostics` 精确。

### 3. 分层语义指纹（完成 ✅）

- `src/sha256.mbt`：原生 FIPS 180-4 SHA-256。
- `src/fingerprint.mbt`：字典完全解析 + 规范化编码（类型域 + 长度前缀 + double
  归一化）+ SHA-256，支持 strict/relaxed。
- CLI `fingerprint INPUT [--relaxed-groups]`；Library API `fingerprint(request, relaxed~)`。
- 测试 `fingerprint is stable across formats and detects semantic change` +
  100 组随机跨格式/压缩性质测试。

### 4. 随机性质测试（完成 ✅）

- `src/property_wbtest.mbt`：种子化 xorshift64 生成器 + 3 个性质测试，共 400 组
  随机用例（对称 diff、round-trip、compact 幂等）。

### 5. 版本（完成 ✅）

- `moon.mod` 与 `cmd/main/options.mbt` 版本升至 0.8.0。

## 测试结果

| 项目 | 结果 |
| --- | --- |
| `moon fmt --check` | ✅ 通过 |
| `moon check --target native` | ✅ 0 错误 |
| `moon test --target native` | ✅ 20/20 |
| `moon test --target wasm-gc` | ✅ 通过 |
| `moon test --target wasm` | ✅ 通过 |
| `moon test --target js` | ⚠️ 编译通过，运行需 Node.js（本机缺失） |
| `moon build --target native --release` | ✅ 通过 |
| CLI 冒烟（diff 对称 / fingerprint） | ✅ 通过 |

## 剩余工作

- `benchmarks/run.py` 需 Go 互操作二进制（`otelprof-interop`）与 `python3`，
  本会话未执行（工具链不在允许清单内）。
- README / docs/algorithms / docs/contest 更新与 demo.sh 演示补充。
- 内存测量（`merge --verify` 峰值 RSS）未在本会话重测。
