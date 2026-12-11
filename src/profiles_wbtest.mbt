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
test "diff classifies changed values and detects equality" {
  let before = minimal_fixture("[1]", "")
  let changed = diff(before, minimal_fixture("[2]", ""))
  assert_false(changed.equal)
  assert_eq(changed.changed, 1)
  assert_eq(changed.added, 0)
  assert_eq(changed.removed, 0)
  assert_true(
    changed.diagnostics.iter().any(d => d.code == "semantic_mismatch"),
  )
  let same = diff(before, before)
  assert_true(same.equal)
  assert_eq(same.changed + same.added + same.removed, 0)
}