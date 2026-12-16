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
/// Two samples that differ only in their stack (stack 1 -> "parse", stack 2 ->
/// "render"), plus a value column so they are distinct as a multiset.
fn stack_swap_fixture(a : Int32, b : Int32) -> Export raise ProfileError {
  let json =
    $|{"dictionary":{"stringTable":["","key","cpu","ns","parse","render"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":4},{"nameStrindex":5}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]},{"lines":[{"functionIndex":2}]}],"stackTable":[{},{"locationIndices":[1]},{"locationIndices":[2]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":\{a},"values":["1"]},{"stackIndex":\{b},"values":["2"]}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
/// The in-range stack swap from the acceptance suite: a legal `stackIndex` that
/// rebinds sample 0 to the other stack must be reported as a `semantic_mismatch`
/// localized to `.stack.locations[0].lines[0].function.name`, not as a
/// missing/added record. This is the precision regression that motivated the
/// residual-multiset pairing.
test "swapped stack index localizes to the function name" {
  let input = stack_swap_fixture(1, 2)
  let candidate = stack_swap_fixture(2, 1)
  let result = verify_merge([input], candidate)
  assert_false(result.valid)
  let mismatches = result.diagnostics.filter(d => d.code == "semantic_mismatch")
  guard mismatches.length() >= 2 else {
    fail(
      "expected two semantic_mismatch diagnostics, got \{mismatches.length()} (total \{result.diagnostics.length()})",
    )
  }
  let mut found = None
  for diagnostic in mismatches {
    if diagnostic.expected is Some(String("parse")) &&
      diagnostic.actual is Some(String("render")) {
      found = Some(diagnostic)
    }
  }
  guard found is Some(diagnostic) else {
    fail("no parse->render mismatch among \{mismatches.length()} mismatches")
  }
  assert_true(
    diagnostic.path.has_suffix(".stack.locations[0].lines[0].function.name"),
  )
  assert_true(diagnostic.source.unwrap_or("").has_prefix("input[0]"))
  assert_true(diagnostic.candidate.unwrap_or("").has_prefix("candidate."))
  assert_true(
    diagnostic.path.has_suffix(
      ".samples[0].stack.locations[0].lines[0].function.name",
    ),
  )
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
/// A profile whose samples share the same observations (values, timestamps),
/// attributes and link — true duplicates — differing only in the stack each one
/// references. This mirrors the acceptance suite's duplicate-sample structure
/// where a stack rebinding is the sole semantic change.
fn stack_samples_fixture(stacks : Array[Int32]) -> Export raise ProfileError {
  let rows = StringBuilder()
  for i, stack in stacks {
    if i > 0 {
      rows.write_string(",")
    }
    rows.write_string(
      "{\"stackIndex\":\{stack},\"attributeIndices\":[1],\"linkIndex\":1,\"values\":[\"9007199254740993\"],\"timestampsUnixNano\":[\"1800000000000000001\"]}",
    )
  }
  let json =
    $|{"dictionary":{"stringTable":["","key","cpu","ns","parse","render"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":4},{"nameStrindex":5}],"linkTable":[{},{"traceId":"AQIDBAAAAAAAAAAAAAAAAA==","spanId":"BQYHCAAAAAA="}],"locationTable":[{},{"lines":[{"functionIndex":1}]},{"lines":[{"functionIndex":2}]}],"stackTable":[{},{"locationIndices":[1]},{"locationIndices":[2]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[\{rows.to_string()}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
/// Whether `diagnostics` contains a `semantic_mismatch` at the function name
/// field with the given expected/actual values.
fn stack_function_name_mismatch(
  diagnostics : Array[Diagnostic],
  expected : String,
  actual : String,
) -> Bool {
  diagnostics.any(d => {
    d.code == "semantic_mismatch" &&
    d.path.has_suffix(".stack.locations[0].lines[0].function.name") &&
    d.expected is Some(String(exp)) &&
    exp == expected &&
    d.actual is Some(String(act)) &&
    act == actual
  })
}

///|
/// The acceptance-suite duplicate-sample structure: [P, P] shares one exact
/// occurrence with [R, P]; the remaining duplicate must pair by observation and
/// localize the stack change to the function name, in both directions and at
/// either sample index.
test "duplicate sample stack rebinding localizes to the function name" {
  let input = stack_samples_fixture([1, 1])
  let candidate = stack_samples_fixture([2, 1])
  let forward = verify_merge([input], candidate)
  assert_false(forward.valid)
  assert_true(
    stack_function_name_mismatch(forward.diagnostics, "parse", "render"),
  )
  let forward_diff = diff(input, candidate)
  assert_false(forward_diff.equal)
  assert_eq(forward_diff.changed, 1)
  assert_eq(forward_diff.removed, 0)
  assert_eq(forward_diff.added, 0)
  // Reversed: [R, P] -> [P, P] must explain render -> parse symmetrically.
  let backward = verify_merge([candidate], input)
  assert_false(backward.valid)
  assert_true(
    stack_function_name_mismatch(backward.diagnostics, "render", "parse"),
  )
  let backward_diff = diff(candidate, input)
  assert_eq(backward_diff.changed, 1)
  assert_eq(backward_diff.removed, 0)
  assert_eq(backward_diff.added, 0)
  // [P, P] -> [P, R]: same counts, the changed sample is the trailing index.
  let trailing = diff(input, stack_samples_fixture([1, 2]))
  assert_false(trailing.equal)
  assert_eq(trailing.changed, 1)
  assert_eq(trailing.removed, 0)
  assert_eq(trailing.added, 0)
  let trailing_result = verify_merge([input], stack_samples_fixture([1, 2]))
  assert_true(
    stack_function_name_mismatch(trailing_result.diagnostics, "parse", "render"),
  )
}

///|
test "duplicate sample reduction reports removal without field diagnostics" {
  let input = stack_samples_fixture([1, 1])
  let reduced = stack_samples_fixture([1])
  let result = diff(input, reduced)
  assert_false(result.equal)
  assert_eq(result.removed, 1)
  assert_eq(result.added, 0)
  assert_eq(result.changed, 0)
  assert_false(result.diagnostics.any(d => d.code == "semantic_mismatch"))
}

///|
test "ambiguous duplicate stack rebinding is not fabricated" {
  let input = stack_samples_fixture([1, 1])
  let candidate = stack_samples_fixture([2, 2])
  let result = diff(input, candidate)
  assert_false(result.equal)
  assert_eq(result.removed, 2)
  assert_eq(result.added, 2)
  assert_eq(result.changed, 0)
  assert_false(result.diagnostics.any(d => d.code == "semantic_mismatch"))
}

///|
test "duplicate stack rebinding counts survive diagnostic budgets" {
  let input = stack_samples_fixture([1, 1])
  let candidate = stack_samples_fixture([2, 1])
  let full = diff(input, candidate)
  assert_eq(full.changed, 1)
  let byte_capped = diff(input, candidate, max_diagnostic_bytes=1)
  let count_capped = diff(input, candidate, limits={
    ..Limits::default(),
    max_diagnostics: 1,
  })
  for capped in [byte_capped, count_capped] {
    assert_eq(capped.equal, full.equal)
    assert_eq(capped.complete, full.complete)
    assert_eq(capped.added, full.added)
    assert_eq(capped.removed, full.removed)
    assert_eq(capped.changed, full.changed)
  }
  assert_true(byte_capped.omitted_diagnostics > 0)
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
