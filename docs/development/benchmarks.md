# 性能基准

## 测试目的

`benchmarks/run.py` 在独立进程中测量 Native CLI 的耗时与峰值内存，覆盖
普通合并、带核验合并和语义 diff。重点关注两类开销：

1. 样本规模增长（1,000 → 40,000 样本）带来的时间与内存变化；
2. 多个样本共享深调用栈时，深栈复用场景的处理开销。

共享调用栈基准用于检验深栈复用场景的处理开销，**不能直接代表**所有真实
生产环境：真实 Profile 的栈深度、栈多样性、属性与链路复杂度差异很大。

## 数据集

| 数据集 | 说明 |
| --- | --- |
| `real_go_cpu` | 真实 Go runtime CPU pprof（随附 `fixtures/cpu.pb`），27 条样本 |
| `synthetic_1000/10000/40000` | 合成两批输入，各含 500/5,000/20,000 条样本（合计 1,000/10,000/40,000），带字典重叠 |
| `shared_stack_96` | 2,000 条样本全部引用同一 96 帧共享栈 |
| `shared_stack_384` | 2,000 条样本全部引用同一 384 帧共享栈 |
| `diff_equal_shared_stack_*` | 对同一共享栈 Profile 做语义等价 diff |
| `diff_different_tiny_budget` | 大量语义差异 + 极小诊断预算（96 帧输入） |

## 共享调用栈构造

`create_shared_stack_fixture(depth, sample_count=2000)` 从
`fixtures/candidate-correct.json` 取首个资源，把其 `stackTable[1]` 的
`locationIndices` 替换为同一个 location 重复 `depth` 次，再让 2,000 条样本
全部引用该栈。因此：

- 96 帧与 384 帧使用**相同**的基础 fixture、样本数量、值生成方式、字典结构
  （除栈深度相关部分外）、输入格式与测量方法；
- 「共享栈」指多条样本复用同一个深调用栈，而不是 96 或 384 个不同函数；
- 每次构造返回全新对象，不同深度之间不会互相污染；
- 不覆盖 `fixtures/` 下的原始文件，基准使用独立临时文件名。

默认深度 `STACK_DEPTHS = (96, 384)`。

## 构建

先完成 release 构建与互操作工具：

~~~sh
. scripts/env.sh
GOPROXY=off scripts/check.sh
~~~

该命令产出 `_build/bin/otelprof`（Native release）与
`_build/bin/otelprof-interop`（Go 互操作工具）。

## 运行

~~~sh
python3 benchmarks/run.py \
  --cli _build/bin/otelprof \
  --interop _build/bin/otelprof-interop \
  --repetitions 3
~~~

可选参数：

- `--repetitions N`：重复次数，默认 3，可取 5 或更高；
- `--stack-depths 96 384`：覆盖默认的栈深度集合；
- `--output path.json`：把结果同时写入文件（stdout 仍输出 JSON）。

标准输出是合法 JSON；运行日志与错误信息输出到 stderr；任一基准失败时
返回非零退出码。

## 测量方法

- 每个基准在**独立新进程**中运行，避免进程内缓存影响；
- 计时用 `time.perf_counter()` 包裹子进程生命周期，取多次运行的
  **中位数**为 `elapsed_ms_median`；
- 内存用 `os.wait4` 的 `ru_maxrss`：Darwin 单位为字节，Linux 单位为 KiB
  （脚本自动换算），取多次运行的**最大值**为 `peak_rss_bytes_max`；
- 带核验合并（`verify=true`）包含提交前回读与独立语义核验。

## JSON 字段

| 字段 | 含义 |
| --- | --- |
| `dataset` | 基准名称 |
| `verify` | 是否带 `--verify`（diff 恒为 true） |
| `stack_depth` | 共享栈深度（仅共享栈基准） |
| `samples` | 样本数 |
| `input_bytes` | 输入字节数（diff 为两侧之和） |
| `elapsed_ms_median/min/max` | 耗时中位数/最小值/最大值 |
| `samples_per_second` | 样本数 / 中位耗时 |
| `peak_rss_bytes_max` | 峰值 RSS 最大值 |
| `output_bytes` | 合并输出字节数（仅合并基准） |
| `equal/added/removed/changed` | diff 判定与计数（仅 diff 基准） |
| `emitted_diagnostics` | 保留的诊断条数（仅 diff 基准） |
| `repetitions` | 重复次数 |

## 性能比较

- `T384_merge / T96_merge`、`T384_verify / T96_verify`、`T384_diff / T96_diff`
  反映共享栈深度增加后的时间变化；
- `RSS384 / RSS96` 反映内存变化；
- `T40000 / T10000` 反映样本规模增长后的时间变化。

384 帧略快于 96 帧不应解读为「更深更快」：进程启动、系统噪声与测量误差
都可能造成这类波动。若观察到明显退化，应以至少 5 次重复复测并分析是否
存在重复展开、重复哈希、重复分配或诊断生成带来的额外开销。

## 2026-12-16 本机 Release 实测

每项重复 3 次。每次 diff 都检查退出码、完整性、相等判定及增删改计数。小预算场景应新增和删除各 1000 条，变更 0 条。

| 数据集 | 操作 | 样本数 | 中位耗时 (ms) | 峰值 RSS (MiB) |
| --- | --- | ---: | ---: | ---: |
| real_go_cpu | merge + verify | 27 | 4.21 | 3.61 |
| synthetic_1000 | merge + verify | 1000 | 15.50 | 7.12 |
| synthetic_10000 | merge + verify | 10000 | 127.96 | 39.70 |
| synthetic_40000 | merge + verify | 40000 | 482.04 | 138.56 |
| shared_stack_96 | merge | 2000 | 16.65 | 8.61 |
| shared_stack_96 | merge + verify | 2000 | 24.12 | 10.36 |
| diff_equal_shared_stack_96 | diff | 2000 | 15.09 | 10.22 |
| shared_stack_384 | merge | 2000 | 16.94 | 8.62 |
| shared_stack_384 | merge + verify | 2000 | 24.40 | 10.39 |
| diff_equal_shared_stack_384 | diff | 2000 | 15.03 | 10.23 |
| diff_different_tiny_budget | diff | 2000 | 158.61 | 11.69 |

384 帧相对 96 帧的耗时和 RSS 倍率分别为 合并 1.02× / 1.00×， 合并并验证 1.01× / 1.00×， 相等 diff 1.00× / 1.00×。40,000 条样本耗时为 10,000 条的 3.77 倍。

## 0.9.0 diff 加速前后对照（7 次交替）

同机同工具链、双方 release、各 7 次交替实测。目标 `diff_different_tiny_budget` 中位耗时下降 87.5%，其余对照项无超过 10% 的退化：

| 数据集 | 0.8.0 中位 (ms) | 0.9.0 中位 (ms) | 变化 |
| --- | ---: | ---: | ---: |
| diff_different_tiny_budget | 156.50 | 19.61 | -87.5% |
| diff_equal_shared_stack_96 | 14.60 | 15.62 | +7.0% |
| diff_equal_shared_stack_384 | 14.43 | 15.46 | +7.1% |
| synthetic_40000 merge + verify | 474.06 | 496.77 | +4.8% |
| shared_stack_96 merge + verify | 23.59 | 25.02 | +6.1% |
| shared_stack_384 merge + verify | 23.76 | 25.51 | +7.4% |

峰值 RSS：目标用例 12.25 MiB → 11.83 MiB（-3.4%），40,000 样本 merge + verify 145.31 MiB → 145.28 MiB（基本不变）。相等 diff 与 merge + verify 的 5–7% 波动落在基准噪声范围内（这些路径不经过被优化的 `add_lazy` 分支，本次改动仅为其增加一次布尔判断）。

## 2026-12-15 历史记录

本轮（2026-12-15）在受限环境中完成了全部 MoonBit 检查，但
`python3 benchmarks/run.py` 未能在本轮执行（Python 执行受环境限制）。
以下为历史本机 Release 中位数（3 次重复），仅作回归参考，不作为本轮实测结果：

| 数据集 | 样本数 | 栈深度 | Verify | 中位耗时 | 峰值 RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| real_go_cpu | 27 | — | 是 | 4.34 ms | 3.95 MiB |
| synthetic_1000 | 1,000 | — | 是 | 15.44 ms | 7.33 MiB |
| synthetic_10000 | 10,000 | — | 是 | 130.09 ms | 45.28 MiB |
| synthetic_40000 | 40,000 | — | 是 | 495.89 ms | 150.61 MiB |
| shared_stack_96 | 2,000 | 96 | 否 | 17.47 ms | — |
| shared_stack_96 | 2,000 | 96 | 是 | 25.17 ms | — |
| shared_stack_384 | 2,000 | 384 | 否 | 16.94 ms | — |
| shared_stack_384 | 2,000 | 384 | 是 | 24.80 ms | — |
| diff_different_tiny_budget | 2,000 | 96 | diff | 172.31 ms | — |

复现方式见「运行」一节；384 帧与 96 帧的比值（`T384/T96`）与 `T40000/T10000`
用于分析深度与规模增长后的开销，不跨机器断言固定阈值。

## 已知局限

- 只在单一 macOS arm64 主机实测；不同 CPU、OS 与工具链结果不可直接比较；
- 合成样本的字典重叠率、属性与链路复杂度是人为构造的；
- 进程级 RSS 不区分堆、栈与页缓存，仅作相对比较；
- 不做固定毫秒阈值的跨机器断言（噪声过大）。

## 如何复现

1. 加载工具链并完成构建：`GOPROXY=off scripts/check.sh`；
2. 运行基准：见上「运行」；
3. 基准结构检查：`python3 -B -m tests.benchmark_checks`。
