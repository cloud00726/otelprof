///|
fn diag_size(d : Diagnostic) -> Int64 {
  @utf8.encode(Json(d).stringify()).length().to_int64()
}

///|
fn long_string(n : Int32) -> String {
  let b = StringBuilder()
  for _ in 0..<n {
    b.write_string("x")
  }
  b.to_string()
}

///|
fn minimal_error(code : String) -> Diagnostic {
  {
    severity: "error",
    code,
    path: "",
    message: "",
    source: None,
    candidate: None,
    expected: None,
    actual: None,
  }
}

///|
/// The regression the 0.9.0 byte-budget fast path introduced: rejecting one
/// oversized diagnostic must not cause a later, smaller diagnostic to be
/// skipped. Here the long error exceeds the budget while the short one fits
/// exactly under it.
test "a short diagnostic is retained after a long one is rejected" {
  let long : Diagnostic = {
    ..minimal_error("missing_record"),
    path: "before[0].resource_profiles[0].scope_profiles[0].profiles[0].samples[0]",
    message: "missing sample occurrence",
    expected: Some(Json::string(long_string(4000))),
  }
  let short = minimal_error("x")
  let long_size = diag_size(long)
  let short_size = diag_size(short)
  guard short_size < long_size else { fail("short must be smaller than long") }
  let findings = Findings::new(max_diagnostic_bytes=long_size - 1)
  findings.add_lazy("error", fn() { long })
  findings.add_lazy("error", fn() { short })
  let result = findings.result()
  assert_false(result.valid)
  assert_eq(result.diagnostics.length(), 1)
  assert_eq(result.diagnostics[0].code, "x")
  assert_eq(result.omitted_diagnostics, 1)
}

///|
/// The short diagnostic is one byte over the remaining budget, so it must be
/// omitted — this pins the exact byte boundary.
test "a short diagnostic one byte over the budget is omitted" {
  let short = minimal_error("x")
  let short_size = diag_size(short)
  let findings = Findings::new(max_diagnostic_bytes=short_size - 1)
  findings.add_lazy("error", fn() { minimal_error("x") })
  let result = findings.result()
  assert_eq(result.diagnostics.length(), 0)
  assert_eq(result.omitted_diagnostics, 1)
}

///|
/// `add_detailed` skips the expensive enrichment when the skeleton alone cannot
/// fit, which is provably safe because enrichment only appends fields.
test "add_detailed skips enrichment when the skeleton cannot fit" {
  let mut enriched = 0
  let skeleton = {
    ..minimal_error("missing_record"),
    path: "before[0].resource_profiles[0].samples[0]",
    message: "missing sample occurrence",
  }
  let budget = diag_size(skeleton) - 1
  let findings = Findings::new(max_diagnostic_bytes=budget)
  findings.add_detailed("error", skeleton, fn(s) {
    enriched += 1
    { ..s, expected: Some(Json::string("detail")), }
  })
  let result = findings.result()
  assert_eq(result.diagnostics.length(), 0)
  assert_eq(result.omitted_diagnostics, 1)
  assert_eq(enriched, 0)
}

///|
/// `add_detailed` enriches when the skeleton fits; if the enriched diagnostic
/// then overflows, it is dropped but the enrichment ran.
test "add_detailed enriches when the skeleton fits" {
  let mut enriched = 0
  let skeleton = minimal_error("missing_record")
  let budget = diag_size(skeleton) + 1000
  let findings = Findings::new(max_diagnostic_bytes=budget)
  findings.add_detailed("error", skeleton, fn(s) {
    enriched += 1
    { ..s, expected: Some(Json::string(long_string(4000))), }
  })
  let result = findings.result()
  assert_eq(enriched, 1)
  assert_eq(result.diagnostics.length(), 0)
  assert_eq(result.omitted_diagnostics, 1)
}

///|
/// A warning retained first can be evicted by an error that would otherwise not
/// fit; `add_detailed` must still perform that eviction.
test "add_detailed evicts a warning to retain an error" {
  let warning = {
    ..minimal_error("orphan_dictionary_item"),
    severity: "warning",
  }
  let skeleton = minimal_error("missing_record")
  let findings = Findings::new(
    max_diagnostic_bytes=diag_size(warning) + diag_size(skeleton) + 4,
  )
  findings.add(warning)
  findings.add_detailed("error", skeleton, fn(s) {
    { ..s, expected: Some(Json::string("d")), }
  })
  let result = findings.result()
  assert_eq(result.diagnostics.length(), 1)
  assert_eq(result.diagnostics[0].code, "missing_record")
  assert_eq(result.omitted_diagnostics, 1)
}
