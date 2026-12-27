# 项目结构与维护入口

| 路径 | 职责 |
| --- | --- |
| `src/` | 可嵌入的 MoonBit 库。协议兼容检查、结构校验、引用遍历、合并、语义核验和压缩都在这里 |
| `cmd/main/` | Native CLI。`options.mbt` 处理参数，`files.mbt` 管理文件与提交，`operations.mbt` 调用库，`report.mbt` 生成报告，`main.mbt` 串联命令生命周期 |
| `cmd/playground/` 与 `web/` | MoonBit JS 桥接，Worker 调用核心库，浏览器渲染核验、采样和压缩结果 |
| `tests/` | Python 端到端与发布验收，调用实际 CLI 和独立 Go 参考工具 |
| `fixtures/` | 可复现的正反例及真实 Go CPU、堆采样 |
| `interop/go/` | Collector pdata 互操作、标准 Go Protobuf 对拍及真实采样转换 |
| `examples/consumer/` | 通过公开库接口编译和运行的独立 MoonBit 下游示例 |
| `benchmarks/run.py` | 同一口径采集 Native CLI 耗时、峰值 RSS、输入及输出字节数 |
| `scripts/` | 构建验收、评审演示、schema 重生成和归档消费入口 |
| `third_party/opentelemetry-proto/` | 与固定基线同步的四份原始 proto 定义 |
| `docs/` | 兼容、验收、第三方来源及赛事材料 |

## 核心数据流

1. `codec.mbt` 按固定 schema 检查输入。Protobuf 支持 packed、unpacked 和混合重复标量，未知 wire 字段拒绝。ProtoJSON 校验别名、类型和数值边界。两种格式解码到同一个 `Export` 表示。
2. `validate.mbt` 和 `references.mbt` 检查七张字典的零项、引用范围、属性键、采样字段及资源实体引用。
3. `merge.mbt` 为各输入分配字典重映射，按依赖顺序去重并重写引用。`compact.mbt` 沿可达引用保留条目，用原有顺序重编号。两者保留源分组、样本和栈帧的顺序及出现次数。
4. `verify.mbt` 分别解析原输入和候选的引用，以结构相等的驻留键比较记录多重集合。共享字典使用语义 ID，差异解析时才展开字段。库的核验入口可独立用于其他合并器产生的候选。
5. CLI 将待提交内容写到目标目录的临时文件，压缩和带核验合并回读实际产物再独立核验。通过后原子改名。报告记录核验、产物提交和报告写入状态。

## 开发与评审

~~~sh
. scripts/env.sh                 # 工具链加载
scripts/check-env.sh             # 环境检查
scripts/check.sh                 # 完整验收（--quick 为快速模式）
python3 benchmarks/run.py \
  --cli _build/bin/otelprof --interop _build/bin/otelprof-interop
python3 -B -m tests.benchmark_checks   # 基准结构检查
~~~

`scripts/demo.sh` 用交付样例验证正常合并、结构合法的错绑候选和压缩。需要运行单套集成测试时，从项目根目录运行 `python3 -B -m tests.acceptance` 或 `python3 -B -m tests.release_checks`，传入 `--cli` 与 `--interop`。

协议语义与边界见 [兼容说明](compatibility.md)。实际命令、结果及性能条件见 [验收记录](acceptance.md)。依赖、固定 proto 和样例授权见 [第三方来源](third-party.md)。开发环境见 [environment.md](development/environment.md)，性能基准见 [benchmarks.md](development/benchmarks.md)。
