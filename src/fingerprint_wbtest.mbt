///|
/// Fingerprint regression tests. The container arrays (`scope_profiles`,
/// `profiles`, `samples`) are multisets in verify's semantics, so a same-level
/// reordering must not change the digest; ordered leaf data (stack frames,
/// value columns, timestamps) must.

///|
/// A single scope entry: `name` is the direct scope name, `value` its sample.
fn scope_entry(name : String, value : Int32) -> String {
  let entry =
    $|{"scope":{"name":"\{name}"},"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":[\{value}]}]}]}
  entry
}

///|
/// Two scopes assembled from full entries, so a caller passes them in either
/// order without changing the name-to-value binding.
fn scopes_fixture(a : String, b : String) -> Export raise ProfileError {
  let head =
    #|{"dictionary":{"stringTable":["","key","cpu","ns"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":2}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[
  let tail = "]}]}"
  decode(@utf8.encode(head + a + "," + b + tail), ProtoJson)
}

///|
test "fingerprint is invariant to scope reordering" {
  let alpha = scope_entry("alpha", 1)
  let beta = scope_entry("beta", 2)
  let ab = scopes_fixture(alpha, beta)
  let ba = scopes_fixture(beta, alpha)
  assert_eq(fingerprint(ab), fingerprint(ba))
  assert_true(verify_merge([ab], ba).valid)
}

///|
/// One scope with two profiles, distinguishable by sample value only.
fn two_profile_fixture(a : Int32, b : Int32) -> Export raise ProfileError {
  let json =
    $|{"dictionary":{"stringTable":["","key","cpu","ns"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":2}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[{"scope":{"name":"alpha"},"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":["\{a}"]}]},{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":["\{b}"]}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
test "fingerprint is invariant to profile reordering" {
  let ab = two_profile_fixture(1, 2)
  let ba = two_profile_fixture(2, 1)
  assert_eq(fingerprint(ab), fingerprint(ba))
  assert_true(verify_merge([ab], ba).valid)
}

///|
test "fingerprint is invariant to sample reordering but not value order" {
  let a = two_profile_fixture(1, 2)
  let reordered = two_profile_fixture(2, 1)
  assert_eq(fingerprint(a), fingerprint(reordered))
  // The value column order is part of a sample's identity.
  let changed = two_profile_fixture(1, 3)
  assert_false(fingerprint(a) == fingerprint(changed))
}

///|
/// Builds a two-sample export with two distinct stacks (parse and render). The
/// stack-table rows are parameterized separately from the sample references so
/// a caller can either renumber the dictionary together with its references (a
/// semantic no-op) or rebind only the references (a semantic change).
fn renumber_fixture(
  stack_a : Int32,
  stack_b : Int32,
  sample_a : Int32,
  sample_b : Int32,
) -> Export raise ProfileError {
  let json =
    $|{"dictionary":{"stringTable":["","key","cpu","ns","parse","render"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":4},{"nameStrindex":5}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]},{"lines":[{"functionIndex":2}]}],"stackTable":[{},{"locationIndices":[\{stack_a}]},{"locationIndices":[\{stack_b}]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":\{sample_a},"values":["1"]},{"stackIndex":\{sample_b},"values":["2"]}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
test "fingerprint is invariant to valid dictionary renumbering" {
  let original = renumber_fixture(1, 2, 1, 2)
  let renumbered = renumber_fixture(2, 1, 2, 1)
  assert_true(validate(original).valid)
  assert_true(validate(renumbered).valid)
  assert_true(verify_merge([original], renumbered).valid)
  assert_true(diff(original, renumbered).equal)
  assert_eq(fingerprint(original), fingerprint(renumbered))
}

///|
/// Rebinding only the sample references without remapping the dictionary rows is
/// a semantic change, not a renumber: the fingerprint must differ, verify must
/// fail, and diff must report inequality.
test "fingerprint detects stack index rebinding without dictionary remapping" {
  let original = renumber_fixture(1, 2, 1, 2)
  let rebound = renumber_fixture(1, 2, 2, 1)
  assert_true(validate(rebound).valid)
  assert_false(verify_merge([original], rebound).valid)
  assert_false(diff(original, rebound).equal)
  assert_false(fingerprint(original) == fingerprint(rebound))
}

///|
/// Stack frame order inside one stack is ordered leaf data: swapping it must
/// change the fingerprint even when the sample values are unchanged.
fn two_frame_stack() -> Export raise ProfileError {
  let json =
    #|{"dictionary":{"stringTable":["","key","cpu","ns","parse","render"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":4},{"nameStrindex":5}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]},{"lines":[{"functionIndex":2}]}],"stackTable":[{},{"locationIndices":[1,2]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":["1"]}]}]}]}]}
  decode(@utf8.encode(json), ProtoJson)
}

///|
test "fingerprint differs when ordered stack frame order changes" {
  let a = two_frame_stack()
  // Build a second export whose single stack has location order [2, 1].
  let json =
    #|{"dictionary":{"stringTable":["","key","cpu","ns","parse","render"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":4},{"nameStrindex":5}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]},{"lines":[{"functionIndex":2}]}],"stackTable":[{},{"locationIndices":[2,1]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":["1"]}]}]}]}]}
  let b = decode(@utf8.encode(json), ProtoJson)
  assert_false(fingerprint(a) == fingerprint(b))
}
