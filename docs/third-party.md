# 第三方来源

- [OpenTelemetry Proto v1.10.0](https://github.com/open-telemetry/opentelemetry-proto/tree/v1.10.0)（Apache-2.0）提供消息字段定义。项目的字段清单由这些定义生成。0.3.0 将基线所需的四个原始定义保存在 third_party/opentelemetry-proto，随本项目根目录的 Apache-2.0 许可证分发。
- [MoonBit OpenTelemetry 0.2.0](https://mooncakes.io/docs/moonbit-community/opentelemetry%400.2.0)（Apache-2.0）、[MoonBit protobuf 0.2.0](https://mooncakes.io/docs/moonbitlang/protobuf%400.2.0)（Apache-2.0 WITH LLVM-exception）和 [MoonBit async 0.22.11](https://mooncakes.io/docs/moonbitlang/async%400.22.11)（Apache-2.0）由 Mooncakes 解析。
- [Collector pdata/pprofile v0.165.0](https://pkg.go.dev/go.opentelemetry.io/collector/pdata/pprofile@v0.165.0)（Apache-2.0）和 [Google pprof](https://github.com/google/pprof/tree/4b15199a2382ffeb668056287a673674129ed6ea)（Apache-2.0）用于 Go 验收及样例生成。Go 模块声明与校验值在 [interop/go](../interop/go)。
- 历史回归样例由本项目用合成数据重建。[Collector 问题 #15084](https://github.com/open-telemetry/opentelemetry-collector/issues/15084) · [修复 PR #15134](https://github.com/open-telemetry/opentelemetry-collector/pull/15134)

- [Google Go Protobuf v1.36.12](https://github.com/protocolbuffers/protobuf-go/tree/v1.36.12)（[BSD-3-Clause](https://github.com/protocolbuffers/protobuf-go/blob/v1.36.12/LICENSE)）用于独立解析三种重复标量编码，依赖许可随上游模块提供。
