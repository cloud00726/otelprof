# 验收样例

| 文件 | 来源 |
| --- | --- |
| a.pb、b.pb | Go pdata 生成的两份独立字典。索引 1 处的函数分别是 parse、render，共享调用者 app，各有两个语义相同的样本 |
| candidate-correct.json | MoonBit CLI 合并 a.pb、b.pb 并在落盘后通过核验的 ProtoJSON |
| candidate-stale-resource.json | 将第二批资源的 service.name 指向同表另一合法字符串，重建资源属性错绑 |
| heap.pprof、heap.pb | Go runtime 在 128 块各 64 KiB 的对象仍存活时采集的真实堆 profile，选取 inuse_space，保留原 pprof 数据。 |
| cpu.pprof、cpu.pb | 约 450 ms 的 Go runtime CPU 采样和对应 OTLP 导出。采样负载为连续 SHA-256 运算，转换器选用 cpu 采样类型，保留栈映射和原 pprof 负载 |

在项目根目录生成或刷新样例。

~~~sh
mkdir -p _build/bin
(cd interop/go && go build -trimpath -o ../../_build/bin/otelprof-interop .)
capture_dir=$(mktemp -d /tmp/otelprof-capture.XXXXXXXX)
cp _build/bin/otelprof-interop "$capture_dir/"
"$capture_dir/otelprof-interop" capture fixtures/cpu.pprof fixtures/cpu.pb
"$capture_dir/otelprof-interop" capture-heap fixtures/heap.pprof fixtures/heap.pb
rm -r "$capture_dir"
python3 -B -m tests.acceptance --cli _build/bin/otelprof \
  --interop _build/bin/otelprof-interop --update-fixtures
~~~

CPU 采样的时间戳、样本数量和栈分布由运行时决定，重采结果可通过同一语义核验。合成 a.pb、b.pb 在固定依赖下可按字节复现。
