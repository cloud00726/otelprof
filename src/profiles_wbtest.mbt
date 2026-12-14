///|
fn minimal_fixture(
  values : String,
  extra : String,
) -> Export raise ProfileError {
  let start =
    #|{"dictionary":{"stringTable":["","key","cpu","ns"],"attributeTable":[{},{"keyStrindex":1,"value":{} }],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":2}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":
  decode(@utf8.encode(start + values + "}]}]}]" + extra + "}]}"), ProtoJson)
}

///|
test "binary and JSON retain the signed and unsigned boundaries" {
  let original = minimal_fixture(
    "[-9223372036854775808,9223372036854775807,9.007199254740993e15]",
    (
      #|,"resource":{"attributes":[{"key":"highest","value":{"intValue":"9223372036854775807"}}]}
    ),
  )
  assert_true(validate(original).valid)
  let copied = decode(encode(original, Protobuf), Protobuf)
  assert_true(verify_merge([original], copied).valid)
  let selection : SamplePath = { resource: 0, scope: 0, profile: 0, sample: 0, }
  let value = inspect(copied, sample=selection).sample.unwrap().stringify()
  assert_true(value.contains("-9223372036854775808"))
  assert_true(value.contains("9223372036854775807"))
  assert_true(value.contains("9007199254740993"))
  let exact = decode(
    @utf8.encode(
      (
        #|{"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"timeUnixNano":18446744073709551615}]}]}],"dictionary":{"stringTable":[""],"attributeTable":[{}],"mappingTable":[{}],"functionTable":[{}],"linkTable":[{}],"locationTable":[{}],"stackTable":[{}]}}
      ),
    ),
    ProtoJson,
  )
  assert_true(
    @utf8.decode(encode(exact, ProtoJson)[:]).contains(
      "\"18446744073709551615\"",
    ),
  )
  assert_true(
    verify_merge([exact], decode(encode(exact, Protobuf), Protobuf)).valid,
  )
}

///|
test "oneof variants and floating-point edge cases survive both formats" {
  let original = minimal_fixture(
    "[1]",
    (
      #|,"resource":{"attributes":[{"key":"typed","value":{"arrayValue":{"values":[{"stringValue":""},{"stringValueStrindex":0},{"boolValue":false},{"intValue":"0"},{"doubleValue":"NaN"},{"doubleValue":"Infinity"},{"doubleValue":"-Infinity"},{"doubleValue":-0},{"bytesValue":"AH+A/w=="},{"arrayValue":{}},{"kvlistValue":{}},{}]}}}]}
    ),
  )
  assert_true(validate(original).valid)
  let copied = decode(encode(original, Protobuf), Protobuf)
  assert_true(verify_merge([original], copied).valid)
  let json = @utf8.decode(encode(copied, ProtoJson)[:])
  for
    word in [
      "\"NaN\"", "\"Infinity\"", "\"-Infinity\"", "\"doubleValue\":-0", "\"AH+A/w==\"",
    ] {
    assert_true(json.contains(word))
  }
  let positive_zero = @utf8.encode(
    json.replace(old="\"doubleValue\":-0", new="\"doubleValue\":0"),
  )
  let changed = decode(positive_zero, ProtoJson)
  assert_false(verify_merge([original], changed).valid)
}

///|
test "malformed wire and fractional integers fail at the field boundary" {
  let bytes = b"\x12\x02\x2a"
  let binary = Ok(decode(bytes, Protobuf)) catch { error => Err(error) }
  assert_true(binary is Err(Structural({ code: "truncated_protobuf", .. })))
  let fractional = Ok(minimal_fixture("[1.000000000000000001]", "")) catch {
    error => Err(error)
  }
  assert_true(fractional is Err(FormatError({ code: "invalid_integer", .. })))
  let conflict = Ok(
    minimal_fixture(
      "[1]",
      (
        #|,"resource":{"attributes":[{"key":"key","value":{"boolValue":true,"intValue":1}}]}
      ),
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(conflict is Err(Structural({ code: "oneof_conflict", .. })))
}

///|
test "report caps preserve a structural error after earlier warnings" {
  let input = minimal_fixture("[3]", "")
  let lower : Limits = { ..Limits::default(), max_diagnostics: 1, }
  let result = verify_merge([input], minimal_fixture("[9]", ""), limits=lower)
  assert_false(result.valid)
  assert_eq(result.diagnostics.length(), 1)
  assert_eq(result.diagnostics[0].code, "semantic_mismatch")
  assert_true(result.omitted_diagnostics > 0)
}

///|
test "semantic dictionary IDs preserve duplicate warnings for an explicit zero row" {
  let json =
    #|{"dictionary":{"stringTable":[""],"attributeTable":[{}],"mappingTable":[{},{}],"functionTable":[{}],"linkTable":[{}],"locationTable":[{}],"stackTable":[{}]}}
  let request = decode(@utf8.encode(json), ProtoJson)
  let checked = validate(request)
  assert_true(checked.valid)
  assert_true(
    checked.diagnostics
    .iter()
    .any(d => {
      d.code == "duplicate_dictionary_item" &&
      d.path.has_suffix(".mapping_table[1]")
    }),
  )
}

///|
fn sample_export(values : Array[String]) -> Export raise ProfileError {
  let rows = values.map(v => "{\"stackIndex\":1,\"values\":[\{v}]}").join(",")
  decode(
    @utf8.encode(
      "{\"dictionary\":{\"stringTable\":[\"\",\"key\",\"cpu\",\"ns\"],\"attributeTable\":[{},{\"keyStrindex\":1,\"value\":{}}],\"mappingTable\":[{}],\"functionTable\":[{},{\"nameStrindex\":2}],\"linkTable\":[{}],\"locationTable\":[{},{\"lines\":[{\"functionIndex\":1}]}],\"stackTable\":[{},{\"locationIndices\":[1]}]},\"resourceProfiles\":[{\"scopeProfiles\":[{\"profiles\":[{\"sampleType\":{\"typeStrindex\":2,\"unitStrindex\":3},\"samples\":[\{rows}]}]}]}]}",
    ),
    ProtoJson,
  )
}

///|
fn empty_groups(count : Int32) -> Export raise ProfileError {
  let parts : Array[String] = []
  for i = 0; i < count; i = i + 1 {
    parts.push("{\"schemaUrl\":\"https://example.com/empty\"}")
  }
  decode(
    @utf8.encode(
      "{\"dictionary\":{\"stringTable\":[\"\"],\"attributeTable\":[{}],\"mappingTable\":[{}],\"functionTable\":[{}],\"linkTable\":[{}],\"locationTable\":[{}],\"stackTable\":[{}]},\"resourceProfiles\":[\{parts.join(",")}]}",
    ),
    ProtoJson,
  )
}

///|
test "diff classifies changed values and detects equality" {
  let before = minimal_fixture("[1]", "")
  let changed = diff(before, minimal_fixture("[2]", ""))
  assert_false(changed.equal)
  assert_true(changed.complete)
  assert_eq(changed.changed, 1)
  assert_eq(changed.added, 0)
  assert_eq(changed.removed, 0)
  assert_true(
    changed.diagnostics.iter().any(d => d.code == "semantic_mismatch"),
  )
  let same = diff(before, before)
  assert_true(same.equal)
  assert_true(same.complete)
  assert_eq(same.changed + same.added + same.removed, 0)
}

///|
test "diff counts duplicate and reduced samples as added and removed" {
  let two = sample_export(["1", "2"])
  let duplicated = sample_export(["1", "2", "1"])
  let extra = diff(two, duplicated)
  assert_false(extra.equal)
  assert_eq(extra.added, 1)
  assert_eq(extra.removed, 0)
  assert_eq(extra.changed, 0)
  let reduced = diff(duplicated, two)
  assert_false(reduced.equal)
  assert_eq(reduced.added, 0)
  assert_eq(reduced.removed, 1)
  assert_eq(reduced.changed, 0)
  let doubled = diff(sample_export(["1", "1"]), sample_export(["1"]))
  assert_eq(doubled.removed, 1)
  assert_eq(doubled.added, 0)
}

///|
test "diff keeps full counts when diagnostics are truncated" {
  let before = sample_export(["1", "2"])
  let after = sample_export(["1", "2", "1"])
  let normal = diff(before, after)
  let capped = diff(before, after, max_diagnostic_bytes=0)
  assert_false(capped.equal)
  assert_true(capped.complete)
  assert_eq(capped.added, normal.added)
  assert_eq(capped.removed, normal.removed)
  assert_eq(capped.changed, normal.changed)
  assert_eq(capped.diagnostics.length(), 0)
  assert_true(capped.omitted_diagnostics > 0)
}

///|
test "diff swaps added and removed when inputs are exchanged" {
  let left = sample_export(["1"])
  let right = sample_export(["1", "7"])
  let forward = diff(left, right)
  assert_eq(forward.added, 1)
  assert_eq(forward.removed, 0)
  let backward = diff(right, left)
  assert_eq(backward.added, 0)
  assert_eq(backward.removed, 1)
}

///|
test "diff attributes equal-count replacements without identity as removed and added" {
  let result = diff(sample_export(["1", "2"]), sample_export(["3", "4"]))
  assert_false(result.equal)
  assert_eq(result.changed, 0)
  assert_eq(result.removed, 2)
  assert_eq(result.added, 2)
}

///|
test "diff marks structurally invalid comparisons as incomplete" {
  let invalid = decode(
    @utf8.encode(
      "{\"dictionary\":{\"stringTable\":[\"\"],\"attributeTable\":[{}],\"mappingTable\":[{}],\"functionTable\":[{}],\"linkTable\":[{}],\"locationTable\":[{}],\"stackTable\":[{}]},\"resourceProfiles\":[{\"scopeProfiles\":[{\"profiles\":[{\"samples\":[{\"stackIndex\":1,\"values\":[\"1\"]}]}]}]}]}",
    ),
    ProtoJson,
  )
  let result = diff(minimal_fixture("[1]", ""), invalid)
  assert_false(result.complete)
  assert_false(result.equal)
}

///|
test "diff strict grouping sees empty groups that relaxed grouping ignores" {
  let single = empty_groups(1)
  let doubled = empty_groups(2)
  let strict = diff(single, doubled)
  assert_false(strict.equal)
  assert_eq(strict.added, 1)
  assert_eq(strict.removed, 0)
  let relaxed = diff(single, doubled, strict_grouping=false)
  assert_true(relaxed.equal)
  assert_eq(relaxed.added + relaxed.removed + relaxed.changed, 0)
}

///|
fn two_sample_fixture(a : Int32, b : Int32) -> Export raise ProfileError {
  let json =
    $|{"dictionary":{"stringTable":["","key","cpu","ns"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":2}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":[\{a}]},{"stackIndex":1,"values":[\{b}]}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
/// The regression from the v0.4.0 diff: exchanging the inputs must not flip the
/// classification. A=[1,2], B=[1,1] shares one exact occurrence; the remaining
/// duplicate context is a multiplicity difference, not a "changed" record.
test "diff is symmetric for duplicate samples" {
  let a = two_sample_fixture(1, 2)
  let b = two_sample_fixture(1, 1)
  let ab = diff(a, b)
  let ba = diff(b, a)
  assert_eq(ab.added, 1)
  assert_eq(ab.removed, 1)
  assert_eq(ab.changed, 0)
  assert_eq(ba.added, 1)
  assert_eq(ba.removed, 1)
  assert_eq(ba.changed, 0)
}

///|
test "fingerprint is stable across formats and detects semantic change" {
  let a = two_sample_fixture(1, 2)
  // Deterministic on the same input.
  assert_eq(fingerprint(a), fingerprint(a))
  // Protobuf and ProtoJSON round-trips share the same digest.
  let pb = decode(encode(a, Protobuf), Protobuf)
  let json = decode(encode(a, ProtoJson), ProtoJson)
  assert_eq(fingerprint(a), fingerprint(pb))
  assert_eq(fingerprint(a), fingerprint(json))
  // A semantic change (sample value) changes the digest.
  let b = two_sample_fixture(1, 1)
  assert_false(fingerprint(a) == fingerprint(b))
}
