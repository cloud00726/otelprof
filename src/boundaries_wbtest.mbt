///|
test "invalid references are rejected even if diagnostics are omitted" {
  let source = samples_fixture([42])
  let json = @utf8.decode(encode(source, ProtoJson)[:])
  for i in [-1, 0, 999] {
    let req = decode(
      @utf8.encode(
        json.replace(old="\"stackIndex\":1", new="\"stackIndex\":\{i}"),
      ),
      ProtoJson,
    )
    for relaxed in [true, false] {
      let (digest, v) = fingerprint_checked(
        req,
        relaxed~,
        max_diagnostic_bytes=1L,
      )
      assert_true(digest is None && !v.valid && v.omitted_diagnostics > 0)
      assert_eq(fingerprint(req, relaxed~), "")
    }
  }
  let (value, v) = fingerprint_checked(source, limits={
    ..Limits::default(),
    max_dictionary_entries: 1,
  })
  assert_true(value is None)
  assert_eq(v.diagnostics[0].code, "dictionary_limit")
  assert_eq(fingerprint(decode(b"{\"resourceProfiles\":[{}]}", ProtoJson)), "")
}

///|
test "checked fingerprints retain typed attributes and relaxed context" {
  let original = minimal_fixture(
    "[1]",
    (
      #|,"resource":{"attributes":[{"key":"tags","value":{"arrayValue":{"values":[{"boolValue":false},{"boolValue":true},{"doubleValue":"3.25"},{"intValue":"-2"},{"doubleValue":-0},{"bytesValue":"AA=="}]}}}]}
    ),
  )
  let binary = decode(encode(original, Protobuf), Protobuf)
  for relaxed in [true, false] {
    let (digest, v) = fingerprint_checked(original, relaxed~)
    assert_true(v.valid)
    assert_eq(digest.unwrap().length(), 64)
    assert_eq(digest.unwrap(), fingerprint(binary, relaxed~))
    assert_false(digest.unwrap() == fingerprint(samples_fixture([1]), relaxed~))
  }
}

///|
test "resource and sample errors prevent digest generation" {
  let x = minimal_fixture(
    "[1]",
    (
      #|,"resource":{"attributes":[{"key":"x","value":{}},{"key":"x","value":{}},{"key":"y","keyStrindex":1,"value":{}}],"entityRefs":[{"idKeys":["absent"],"descriptionKeys":["absent"]},{"type":"node"}]}
    ),
  )
  let (digest, v) = fingerprint_checked(x)
  assert_true(digest is None)
  for
    code in [
      "duplicate_attribute_key", "key_reference_conflict", "entity_type_required",
      "entity_identity_required", "unknown_entity_key",
    ] {
    assert_true(v.diagnostics.any(d => d.code == code))
  }
  let json = @utf8.decode(encode(samples_fixture([3]), ProtoJson)[:])
  let bad = json
    .replace(
      old="\"sampleType\":",
      new="\"profileId\":\"AQ==\",\"originalPayloadFormat\":\"pprof\",\"sampleType\":",
    )
    .replace(
      old="\"stackIndex\":1",
      new="\"stackIndex\":1,\"timestampsUnixNano\":[\"1\",\"2\"]",
    )
  let issues = validate(decode(@utf8.encode(bad), ProtoJson))
  for code in ["invalid_id", "payload_pair_conflict", "sample_length_conflict"] {
    assert_true(issues.diagnostics.any(d => d.code == code))
  }
  assert_true(
    validate(minimal_fixture("[]", "")).diagnostics.any(d => {
      d.code == "empty_sample"
    }),
  )
}

///|
test "malformed wire tags and values" {
  for
    (bytes, code) in [
      (b"\x00", "invalid_tag"),
      (b"\x08\x01", "wrong_wire_type"),
      (b"\x80\x80\x80\x80\x80\x80\x80\x80\x80\x02", "invalid_varint"),
      (b"\x12\x00\x12\x00", "duplicate_field"),
      (b"\x1a\x00", "unknown_field"),
      (b"\x0a\x03\x1a\x01\xff", "invalid_utf8"),
      (b"\x0a\x01\x80", "truncated_protobuf"),
    ] {
    let result = Ok(decode(bytes, Protobuf)) catch { e => Err(e) }
    guard result is Err(error) else { fail(code) }
    assert_eq(error.diagnostic().code, code)
  }
}

///|
test "bad json and duplicate aliases" {
  for
    (text, code) in [
      ("[]", "invalid_json_value"),
      ("{", "invalid_json"),
      ("{\"resourceProfiles\":{}}", "invalid_json_value"),
      ("{\"resourceProfiles\":[],\"resource_profiles\":[]}", "duplicate_field"),
      ("{\"unknown\":null}", "unknown_field"),
      ("{\"resourceProfiles\":[null]}", "invalid_json_value"),
    ] {
    let result = Ok(decode(@utf8.encode(text), ProtoJson)) catch { e => Err(e) }
    guard result is Err(error) else { fail(code) }
    assert_eq(error.diagnostic().code, code)
  }
}

///|
test "normalize interleaved packed and unpacked attributes in wire order" {
  let mixed = b"\x10\x01\x12\x02\x02\x03\x10\x04"
  let normalized = normalize_wire(mixed[:], Sample, "sample", 0)
  assert_eq(normalized.unwrap(), b"\x12\x01\x01\x12\x02\x02\x03\x12\x01\x04")
  assert_true(
    normalize_wire(normalized.unwrap()[:], Sample, "sample", 0) is None,
  )
}

///|
test "exact integer bounds, exponent notation and Collector identifiers" {
  for
    (raw, expected) in [
      ("-1200e-2", "-12"),
      ("0e+999", "0"),
      ("000.0100E+2", "1"),
      ("12e2", "1200"),
    ] {
    assert_eq(decimal_integer(Json::string(raw), "sample"), expected)
  }
  for raw in ["", "-", "3.", "1e-", "1.2", "1e-500", "1e+99999", "1x"] {
    let result = Ok(decimal_integer(Json::string(raw), "sample")) catch {
      e => Err(e)
    }
    assert_true(result is Err(FormatError({ code: "invalid_integer", .. })))
  }
  let hex = "AabbCcDd00112233"
  assert_eq(json_blob(hex, "link.span_id"), b"\xaa\xbb\xcc\xdd\x00\x11\x22\x33")
  assert_eq(json_blob(hex + hex, "link.trace_id").length(), 16)
}
