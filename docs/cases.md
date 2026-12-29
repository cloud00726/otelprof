# 四个可复现的 OTLP Profiles 案例

[直接在浏览器操作](https://cloud00726.github.io/otelprof/) · [样例来源及重采方法](../fixtures/README.md)

命令从已运行 `scripts/check.sh` 的项目根目录执行。浏览器使用相同的 MoonBit 核心库。请先将 pprof 转为 OTLP。

## Playground

页面从主分支构建。支持混用 Protobuf（.pb、.protobuf）与 ProtoJSON（.json）。文件在本地 Worker 内处理，每个文件上限 2 MiB，超时 15 秒。切换功能或点击「恢复示例输入」可清空自定义文件。

- **合并核验**　先看默认错绑，再切换正确候选。可独立替换 A、B、候选三份文件，未替换的源默认为 a.pb、b.pb。
- **语义 Diff**　左侧变更前默认使用正确候选，变更后可选错绑或仅新增孤立项。前者修改 1 条，后者语义相同。可替换任一输入。比较未完成时不展示差异计数。
- **根因分析**　核验与 Diff 展示前 10 条错误。资源属性键能与解码结果交叉验证时，列出索引、候选表中同名项和所属资源的样本数。资源样本数不代表每条样本自身发生修改。其他差异按路径分类，排查建议不证明具体故障步骤。下载 JSON 可查看完整返回结果，诊断仍受核心库预算限制。
- **采样火焰图**　按函数名路径从根至叶聚合所有 Profile，每条样本记录贡献 1，宽度不代表 CPU 时间或分配字节。搜索 `burnCPU`，点击色块聚焦，使用「上一级」或「全图」返回。单次渲染最多 3,000 个节点，过大输入请用 CLI。
- **字典压缩**　回读核验通过后可下载压缩文件。

## 1. 采集器排障，定位 CPU 和堆采样来源

仓库保存了一次真实 Go runtime/pprof 捕获的 CPU 与堆数据、原始 pprof 和转换后的 OTLP。分别提取首个样本，确认服务名、计量单位和调用栈。

~~~sh
cli=_build/bin/otelprof
"$cli" inspect fixtures/cpu.pb --sample 0/0/0/0 --json
"$cli" inspect fixtures/heap.pb --sample 0/0/0/0 --json
~~~

| 固定输入 | 样本数 | 类型 | 单位 |
| --- | ---: | --- | --- |
| cpu.pb | 27 | cpu | nanoseconds |
| heap.pb | 10 | inuse_space | bytes |

CPU 文件的首个叶帧为 `runtime.notewakeup`。这是单条采样，不能据此判断最耗时函数。重新采样时样本数和栈都可能变化。

## 2. 合并器回归，定位合法索引指向错误属性键

两个独立字典的第一项分别对应 parse 和 render。这里用 Go 生成的合成输入和刻意构造的错绑候选复现静默数据错误。

~~~sh
cli=_build/bin/otelprof
"$cli" validate fixtures/candidate-stale-resource.json
"$cli" verify fixtures/a.pb fixtures/b.pb --candidate fixtures/candidate-stale-resource.json
"$cli" verify fixtures/a.pb fixtures/b.pb --candidate fixtures/candidate-correct.json
~~~

三条命令的预期退出码依次为 0、1、0。第二条报告 `semantic_mismatch`，在 `candidate.resource_profiles[1].resource.attributes[0].key` 处期望 `service.name`，实际为 `app.go`。集成到自动化流程时，应同时检查诊断类型和路径，避免把读取错误当成检出错绑。

## 3. 归档前清除不可达字符串

运行 `scripts/demo.sh _build/bin/otelprof`。脚本在临时目录给正确候选追加一个无人引用的字符串 `unused-demo-symbol`，压缩、回读并验证。浏览器可下载压缩文件。以相同的 ProtoJSON 编码口径测量，从 3,149 B 减至 3,128 B。对已清理的候选再次压缩，移除项数为零。此处只演示可达性清理，节省比例随文件而变。

## 从源码重建

运行 `scripts/build-web.sh` 生成 `_build/site` 并执行 Node 端端到端测试。用 `scripts/coverage.sh` 生成报告，再运行 `cp -R _build/coverage/html _build/site/coverage`（首次构建）和 `python3 -m http.server 8000 --directory _build/site`，访问 http://localhost:8000/ 。线上版本由 gh-pages 分支托管。

README 动图按 CLI 的 JSON 实测值编排。需要重制时，在可解析 sharp 0.35.6 的 Node 环境中运行 `node scripts/demo-gif.cjs`。普通构建与验收无需 sharp。

## 4. 检查采集器升级是否把 CPU 样本绑到了堆调用栈 <a id="profile-audit"></a>

[脚本](../examples/profile-audit/run.py)用于在上线前检查一次合并。仓库里的 CPU 和堆数据来自真实 Go runtime/pprof 工作负载。错绑由脚本注入，用于演练，不代表 Collector 存在这一缺陷。复现请使用主分支，在仓库根目录运行。

~~~sh
moon update
scripts/check.sh
python3 examples/profile-audit/run.py --live
~~~

完整验收会自动执行固定回放。已构建 CLI 与 Go 工具时，可直接执行 `python3 examples/profile-audit/run.py`。加上 `--live` 会在本机采集 CPU 计算和堆分配数据，再转换为 OTLP。固定回放和实时采集分别写入 `_build/profile-audit/replay/` 和 `_build/profile-audit/live/`。采样可能包含本机路径和原始负载，报告留在本地。

| 检查 | 固定回放的可观测结果 |
|---|---|
| 两种合并实现 | MoonBit 和 Collector 各自合并 27 条 CPU 与 10 条堆样本，Go 独立展开结果均与两份源数据相同 |
| 编码对照 | 合并产物经 Go 导出为 clean.json，重新核验通过 |
| 注入单点错误 | 只将首条 CPU 样本的 stackIndex 从 1 改为 28，指向第一条堆调用栈 |
| 结构与语义 | validate 退出 0，verify 退出 1，错误路径包含 samples[0].stack |
| 差异报告 | 1 字节与 1 MiB 诊断预算下均为新增 0、移除 0、修改 1。受影响的源服务为 otelprof-cpu-example |
| 恢复 | 从原始文件重建 repaired.pb，Go 快照与原始数据一致 |

在 [Playground](https://cloud00726.github.io/otelprof/) 的语义 Diff 中依次选择 `clean.json` 与 `rebound.json`，查看调用栈差异。合并核验选择 `fixtures/cpu.pb`、`fixtures/heap.pb` 与 `rebound.json`，再改为 `repaired.pb` 对比。实时模式请改用 live 目录内同次采集的两份输入。样本数和符号随主机变化，脚本按语义校验，不依赖固定行号。

脚本仅在预期的错误被准确发现、重建后恢复一致时返回 0。实际部署验证外部候选时，直接运行 `otelprof verify cpu.pb heap.pb --candidate candidate.pb --json`，任何非零退出码都应阻止该候选进入下一环节。
