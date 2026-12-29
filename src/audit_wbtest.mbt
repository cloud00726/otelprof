///|
fn audit_profile(
  service : String,
  value : Int32,
  scope : String,
  id : String,
) -> Export raise {
  let base = samples_fixture([value])
  let json = @utf8.decode(encode(base, ProtoJson)[:])
    .replace(
      old="\"scopeProfiles\":",
      new="\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"\{service}\"}}]},\"scopeProfiles\":",
    )
    .replace(
      old="\"profiles\":",
      new="\"scope\":{\"name\":\"\{scope}\"},\"profiles\":",
    )
    .replace(
      old="\"sampleType\":",
      new="\"profileId\":\"\{id}\",\"sampleType\":",
    )
  let x = decode(@utf8.encode(json), ProtoJson)
  assert_true(validate(x).valid)
  x
}

///|
test "relaxed profiles preserve scope changes and uniquely anchored profile IDs" {
  let id = "AQAAAAAAAAAAAAAAAAAAAA=="
  let a = audit_profile("api", 1, "old", id)
  let b = audit_profile("api", 2, "new", id)
  for strict in [true, false] {
    let d = diff(a, b, strict_grouping=strict, summary=true)
    assert_true(d.complete && !d.equal)
    if strict {
      // Both the scope name and its descendants changed, so no unique scope anchor exists.
      assert_eq(d.added, 1)
      assert_eq(d.removed, 1)
      assert_eq(d.changed, 0)
      assert_true(
        d.diagnostics.any(x => {
          x.code == "missing_record" && x.path.has_suffix("scope_profiles[0]")
        }),
      )
    } else {
      assert_true(
        d.diagnostics.any(x => {
          x.path.contains("scope") &&
          x.expected is Some(String("old")) &&
          x.actual is Some(String("new"))
        }),
      )
    }
    assert_false(verify_merge([a], b, strict_grouping=strict).valid)
  }
  let relaxed = diff(a, b, strict_grouping=false, summary=true)
  assert_eq(relaxed.changed, 2)
  assert_eq(relaxed.added + relaxed.removed, 0)
  for g in relaxed.summary.unwrap().groups {
    assert_eq(g.profile_id, Some(id))
    assert_eq(g.service_name, Some("api"))
  }
  let empty = merge([]).request.unwrap()
  let removed = diff(a, empty, strict_grouping=false)
  assert_eq(removed.removed, 1)
  assert_true(
    removed.diagnostics.any(x => {
      x.expected.unwrap_or(Json::null()).stringify().contains("old")
    }),
  )
}

///|
test "top groups conserve counts across budget and group ordering" {
  let a = "AQAAAAAAAAAAAAAAAAAAAA=="
  let b = "AgAAAAAAAAAAAAAAAAAAAA=="
  let left = [
    audit_profile("api", 1, "x", a),
    audit_profile("db1", 1, "y", b),
    audit_profile("api", 1, "z", b),
  ]
  let right = [
    audit_profile("api", 2, "x", a),
    audit_profile("db1", 2, "y", b),
    audit_profile("api", 2, "z", b),
  ]
  let x = merge(left).request.unwrap()
  let y = merge(right).request.unwrap()
  for top in [5, 0, 1, 2, 3, -1] {
    let d = diff(
      x,
      y,
      strict_grouping=false,
      summary=true,
      top~,
      max_diagnostic_bytes=1L,
    )
    let s = d.summary.unwrap()
    assert_true(d.complete && !d.equal && d.diagnostics.is_empty())
    assert_eq(d.changed, 3)
    assert_eq(s.total_groups, 3)
    assert_eq(s.groups.length() + s.remaining_groups, 3)
    assert_eq(s.groups.length() + s.remaining_changed, 3)
    for i, g in s.groups {
      assert_eq(g.service_name, Some(if i == 2 { "db1" } else { "api" }))
      assert_eq(g.profile_id, Some(if i == 0 { a } else { b }))
      assert_eq(g.stack, Some("cpu"))
    }
  }
}

///|
test "diagnostics priority, lazy evaluation and merged totals" {
  let e = minimal_error("overflow")
  let w = { ..e, severity: "warning", code: "unused", }
  let f = Findings::new(limits={ ..Limits::default(), max_diagnostics: 1, })
  f.add_lazy("warning", fn() { w })
  f.add_lazy("error", fn() { e })
  f.add_lazy("error", fn() { abort("over count") })
  f.add_detailed("warning", w, fn(_) { abort("over count") })
  let r = f.result()
  assert_eq(r.diagnostics[0].code, "overflow")
  assert_eq(r.omitted_diagnostics, 3)
  let tight = Findings::new(max_diagnostic_bytes=0L)
  tight.add_lazy("warning", fn() { abort("over bytes") })
  tight.merge(r)
  let combined = tight.result()
  assert_false(combined.valid)
  assert_eq(combined.omitted_diagnostics, 5)
  assert_true(combined.diagnostics.is_empty())
}

///|
test "invalid references and aggregate dictionary limits fail closed" {
  let invalid = decode(b"{\"resourceProfiles\":[{}]}", ProtoJson)
  assert_true(merge([invalid]).request is None)
  assert_true(compact(invalid).request is None)
  let x = samples_fixture([5])
  let y = decode(
    @utf8.encode(
      @utf8.decode(encode(x, ProtoJson)[:]).replace(
        old="\"ns\"",
        new="\"ticks\"",
      ),
    ),
    ProtoJson,
  )
  let limits = { ..Limits::default(), max_dictionary_entries: 14, }
  assert_true(validate(x, limits~).valid && validate(y, limits~).valid)
  let result = merge([x, y], limits~)
  assert_true(result.statistics is None)
  assert_eq(result.batches.length(), 1)
  assert_true(result.request is None && !result.validation.valid)
  assert_true(
    result.validation.diagnostics.any(d => d.path == "output.dictionary"),
  )
  assert_true(inspect(x).sample is None)
  let bad = Ok(
    inspect(x, sample={ resource: 0, scope: 0, profile: 0, sample: 1, }),
  ) catch {
    e => Err(e)
  }
  guard bad is Err(err) else { fail("accepted out of range selection") }
  assert_eq(err.diagnostic().code, "sample_selection")
}

///|
test "wire integers, oneof, depth and byte limits reject precise violations" {
  for
    (data, kind, code) in [
      (b"\x08\x80\x80\x80\x80\x10", Sample, "integer_overflow"),
      (b"\x10\x80\x80\x80\x80\x10", Resource, "integer_overflow"),
      (b"\x0a\x01x\x10\x01", AnyValue, "oneof_conflict"),
    ] {
    let r = Ok(normalize_wire(data[:], kind, "test", 0)) catch { e => Err(e) }
    guard r is Err(err) else { fail(code) }
    assert_eq(err.diagnostic().code, code)
  }
  assert_true(normalize_wire(b""[:], Resource, "resource", 64) is None)
  let depth = Ok(normalize_wire(b""[:], Resource, "resource", 65)) catch {
    e => Err(e)
  }
  assert_true(depth is Err(Structural({ code: "nesting_limit", .. })))
  for format in [ProtoJson, Protobuf] {
    let data = encode(samples_fixture([1]), format)
    let limit = { ..Limits::default(), max_input_bytes: data.length(), }
    assert_true(validate(decode(data, format, limits=limit)).valid)
    let result = Ok(
      decode(data, format, limits={
        ..limit,
        max_input_bytes: data.length() - 1,
      }),
    ) catch {
      e => Err(e)
    }
    assert_true(result is Err(Structural({ code: "input_limit", .. })))
  }
}

///|
test "unsigned fields preserve maxima and reject overflow" {
  let x = minimal_fixture(
    "[1]", ",\"resource\":{\"droppedAttributesCount\":4294967295}",
  )
  let json = @utf8.decode(encode(x, ProtoJson)[:]).replace(
    old="\"lines\":",
    new="\"address\":\"18446744073709551615\",\"lines\":",
  )
  let y = decode(@utf8.encode(json), ProtoJson)
  let round = @utf8.decode(
    encode(decode(encode(y, Protobuf), Protobuf), ProtoJson)[:],
  )
  assert_true(
    round.contains("4294967295") && round.contains("18446744073709551615"),
  )
  for
    bad in [
      json.replace(old="4294967295", new="4294967296"),
      json.replace(old="18446744073709551615", new="18446744073709551616"),
    ] {
    let result = Ok(decode(@utf8.encode(bad), ProtoJson)) catch { e => Err(e) }
    assert_true(result is Err(FormatError({ code: "invalid_json_value", .. })))
  }
}

///|
/// Exhaust every ordered binary sequence of length 0..4. The independent
/// oracle counts zeros and ones, without dictionary or record-key interners.
test "961 ordered pairs agree with a binary histogram oracle" {
  let cases : Array[(Export, Int32, Int32)] = []
  for n in 0..<5 {
    for mask in 0..<(1 << n) {
      let values : Array[Int32] = []
      let mut ones = 0
      for i in 0..<n {
        let bit = (mask >> i) & 1
        values.push(bit)
        ones += bit
      }
      let request = samples_fixture(values)
      assert_true(validate(request).valid)
      cases.push((request, n, ones))
    }
  }
  assert_eq(cases.length(), 31)
  for (x, n, ones) in cases {
    for (y, m, other) in cases {
      let expected = n == m && ones == other
      let d = diff(x, y, summary=true, top=0, max_diagnostic_bytes=1L)
      assert_true(d.complete)
      assert_eq(d.equal, expected)
      assert_eq(verify_merge([x], y).valid, expected)
      assert_eq(d.added - d.removed, m - n)
      let s = d.summary.unwrap()
      assert_eq(s.remaining_changed, d.changed)
      assert_eq(s.remaining_removed, d.removed)
      assert_eq(s.remaining_added, d.added)
    }
  }
}

///|
test "malformed nested keys, empty keys, and out of range references" {
  let request = minimal_fixture(
    "[1]",
    (
      #|,"resource":{"attributes":[{"key":"meta","value":{"kvlistValue":{"values":[{"key":"x","value":{}},{"key":"x","value":{}}]}}},{"key":"","value":{}},{"keyStrindex":999,"value":{}}]}
    ),
  )
  let v = validate(request)
  for
    code in [
      "duplicate_attribute_key", "empty_attribute_key", "index_out_of_range",
    ] {
    assert_true(v.diagnostics.any(d => d.code == code))
  }
  let text = @utf8.decode(encode(samples_fixture([1]), ProtoJson)[:])
    .replace(old="\"keyStrindex\":1", new="\"keyStrindex\":0")
    .replace(
      old="\"stackIndex\":1",
      new="\"attributeIndices\":[99],\"stackIndex\":1",
    )
  let broken = validate(decode(@utf8.encode(text), ProtoJson))
  assert_true(
    broken.diagnostics.any(d => {
      d.code == "empty_attribute_key" && d.path.contains("attribute_table")
    }),
  )
  assert_true(
    broken.diagnostics.any(d => {
      d.code == "index_out_of_range" && d.path.contains("attribute_indices")
    }),
  )
}

///|
test "inline and indexed attribute keys agree, missing metadata remains optional" {
  let inline = minimal_fixture(
    "[1]", ",\"resource\":{\"attributes\":[{\"key\":\"key\",\"value\":{}}]}",
  )
  let indexed = minimal_fixture(
    "[1]", ",\"resource\":{\"attributes\":[{\"keyStrindex\":1,\"value\":{}}]}",
  )
  assert_true(verify_merge([inline], indexed).valid)
  assert_eq(fingerprint(inline), fingerprint(indexed))
  let empty = decode(b"{}", ProtoJson)
  assert_true(validate(empty).valid && diff(empty, empty).equal)
  let x = minimal_fixture(
    "[1]", ",\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"boolValue\":true}}]}",
  )
  let d = diff(x, empty, summary=true)
  assert_eq(d.removed, 1)
  assert_true(d.summary.unwrap().groups[0].service_name is None)
  assert_true(d.summary.unwrap().groups[0].stack is None)
  assert_eq(json_blob("-_8=", "payload"), b"\xfb\xff")
  let number = Ok(decimal_integer(Json::boolean(true), "value")) catch {
    e => Err(e)
  }
  assert_true(number is Err(FormatError({ code: "invalid_integer", .. })))
}

///|
test "summary ranks repeated service changes ahead of singleton changes" {
  let id = "AQAAAAAAAAAAAAAAAAAAAA=="
  let x = merge([
    audit_profile("web", 1, "a", id),
    audit_profile("web", 2, "b", id),
    audit_profile("api", 3, "c", id),
  ]).request.unwrap()
  let y = merge([
    audit_profile("web", 4, "a", id),
    audit_profile("web", 5, "b", id),
    audit_profile("api", 6, "c", id),
  ]).request.unwrap()
  let d = diff(x, y, strict_grouping=false, summary=true, top=1)
  let s = d.summary.unwrap()
  assert_eq(d.changed, 3)
  assert_eq(s.groups[0].changed, 2)
  assert_eq(s.groups[0].service_name, Some("web"))
  assert_eq(s.remaining_changed, 1)
}
