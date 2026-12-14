# 分层语义指纹

## 目标

生成稳定、可复现、跨文件与跨进程的语义指纹：语义相同但字典排列、索引编号、
编码格式不同的 Profile 得到相同指纹；语义变化以极高概率改变指纹。

## 规范化编码

`fingerprint.mbt` 先 `expand_dictionary` 完全解析字典，再用 `expand_message`
把每个 resource（strict）或每个带资源/作用域上下文的 profile（relaxed）展开为
纯内容。随后做规范化字节编码：

- 类型域分离：Null/Bool/Number(String repr)/Number(double)/String/Array/Object
  各用独立标签。
- 长度前缀：字符串与字节使用 8 字节大端长度前缀。
- 整数：以 `repr` 精确十进制保留（大整数不丢精度）。
- 浮点：NaN 归一为固定 quiet NaN，`-0.0` 与 `0.0` 区分（与 verify 语义一致）。
- 对象键排序、数组保持顺序、多重集合先编码每个成员再按字节排序。

头为 `otelprof-fingerprint\x00<version>\x00<grouping>\x00`，随后按排序后的成员
逐个写入长度前缀字节。

## 哈希

对「头 + 规范化字节」计算 SHA-256（`sha256.mbt`，FIPS 180-4 原生实现），输出
64 位十六进制摘要。

## 不变性

字典重编号、合法同层重排、Protobuf/ProtoJSON 跨格式、字典无损压缩都不改变
指纹；采样值、调用栈顺序、属性语义绑定等任何语义变化都会改变指纹。

## 与严格核验的关系

指纹仅用于快速判异与子树索引；绝对等价仍由 `verify_merge` 的结构化相等保证，
不因 SHA-256 碰撞产生错误等价判定。
