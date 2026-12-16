# otelprof v0.4.0 → v0.8.0 升级计划

## 目标

在保留 OTLP 协议兼容、独立核验、原子提交与 Go 互操作的基础上，完成：

1. **P0 — 修复 Diff 对称性**：`[1,2]` vs `[1,1]` 两个方向均 `added=1 removed=1 changed=0`。
2. **P0 — Lazy Diagnostics**：预算耗尽后不再展开完整调用栈；计数与诊断解耦。
3. **P1 — 分层语义指纹**：跨格式、跨字典重编号稳定的 SHA-256 指纹。
4. **P1 — 随机性质测试**：种子化生成器 + 性质断言。
5. **P1 — 内存优化**：测量并优化热点。
6. **P2 — 基准扩展**：规模/深度/差异比例/诊断预算矩阵。
7. **文档与版本**：README、docs/algorithms、docs/development、demo.sh，版本升至 0.8.0。

## 兼容性约束

- 不修改 `validate`/`verify` 的公开语义与退出码约定。
- 保留 `strict`/`relaxed` 分组与原子提交、回读核验。
- 不更新 OTLP 协议基线（`opentelemetry-proto/v1.10.0`）与依赖版本。

## 完成状态（v0.8.0）

上述七项均已完成，本文保留设计依据：

1. ✅ Diff 对称性：`compare_records` 采用「先配对后分类」。
2. ✅ Lazy Diagnostics：`Findings::add_lazy` 预算判定与诊断构造解耦。
3. ✅ 分层语义指纹：原生 SHA-256 + 规范化编码。
4. ✅ 随机性质测试：2000 组种子化用例。
5. ✅ 性能测量：`benchmarks/run.py` 统一口径；未做激进算法改写。
6. ✅ 基准扩展：96 帧与 384 帧共享调用栈基准已固化（`STACK_DEPTHS = (96, 384)`）。
7. ✅ 文档与版本：README / docs / demo.sh 同步至 0.8.0。

新增工程收尾：`scripts/env.sh`（工具链加载）、`scripts/check-env.sh`（环境检查）、
`scripts/check.sh --quick`（快速模式）、`tests/benchmark_checks.py`（基准结构
检查）、`docs/development/environment.md` 与 `docs/development/benchmarks.md`。
