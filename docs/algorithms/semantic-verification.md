# 语义核验与对称 Diff 算法

## 独立字典解析

每份导出从自身字典还原语义：`expand_dictionary` 把七张字典（string_table、
attribute_table、mapping_table、function_table、link_table、location_table、
stack_table）按引用依赖顺序展开为内容，`expand_message` 把记录里的 `*_strindex`、
`*_index`、`*_indices` 替换为被引用项。核验从不假设两份输入的字典彼此对齐，
因此字典重编号、重排、跨 Protobuf/ProtoJSON 编码都不产生虚假差异。

## 结构驻留与语义 ID

`dictionary_projection` 用规范化的 JSON 字符串把每个已解析字典项驻留为小整数
ID；`Record::new` 把记录身份（kind + 已解析 values + 子记录键的多重集合）驻留为
`RecordKey`。等价即同 ID，比较由此降为整数多重集合匹配。

## 对称多重集合匹配

`compare_records` 先按完整身份（`record.key`）消除完全相同的记录，再对剩余记录
做可靠配对：

```
equal   = Σ_k min(countA[k], countB[k])        (k = 完整身份)
changed = 两侧都恰好出现一次的可靠身份中取值不同的记录数
removed = |A| - equal - changed
added   = |B| - equal - changed
```

可靠配对键按优先级依次为：`profile_identity`（非空且唯一的 profile_id）、完整
`values`、`child_identity`（排序后的子键多重集合）、`sample_observations`
（values+timestamps）、`sample_context`（stack+link+attributes+timestamps）。
关键约束：配对键必须在**原始**多重集合中于两侧都恰好出现一次——重复身份（含
重复 Profile ID）不会被某次精确匹配后留下的残留误当作可靠锚点。

这保证 `Equal/Changed` 对称、`Added(A,B)=Removed(B,A)`、`Diff(A,A)={0,0,0}`，且
同层记录重排、字典重编号都不改变统计。

## 诊断与计数解耦

`Counts`（added/removed/changed）在匹配过程中独立累计，与最终保留多少诊断无关。
`difference` 只在 changed 配对时递归定位字段级差异；每条差异对应一条
`semantic_mismatch` 诊断，同一记录多字段变化只累计一次 changed。

## 复杂度与适用边界

对 N 条记录：规范化 O(N·栈深·帧宽)，多重集合匹配 O(N)。等价判定是结构化精确
判定（不依赖哈希）；fingerprint 的 SHA-256 只是便宜的判异预言。`verify` 与
`diff` 共用 `verify_core`，因此 verify 的等价能力与 diff 的统计口径一致。
