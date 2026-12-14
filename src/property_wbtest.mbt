///|
/// Seeded deterministic PRNG (xorshift64).
priv struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : Int64) -> Rng {
  { state: seed.reinterpret_as_uint64() ^ 0x9E3779B97F4A7C15, }
}

///|
fn Rng::next(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn Rng::int(self : Rng, bound : Int32) -> Int32 {
  if bound <= 1 {
    return 0
  }
  (self.next() % bound.to_uint64()).to_int()
}

///|
/// A profile with `values` samples sharing one stack (so they differ only in the
/// value column — exactly the duplicate-context case the symmetric diff must
/// classify deterministically).
fn samples_fixture(values : Array[Int32]) -> Export raise ProfileError {
  let head =
    #|{"dictionary":{"stringTable":["","key","cpu","ns"],"attributeTable":[{},{"keyStrindex":1,"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":2}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[
  let tail = "]}]}]}]}"
  let samples = StringBuilder()
  for i, v in values {
    if i > 0 {
      samples.write_string(",")
    }
    samples.write_string("{\"stackIndex\":1,\"values\":[\{v}]}")
  }
  decode(@utf8.encode(head + samples.to_string() + tail), ProtoJson)
}

///|
/// Mutate `n` randomly chosen sample values in place.
fn mutate(values : Array[Int32], rng : Rng, n : Int32) -> Array[Int32] {
  let out = values.copy()
  for _ in 0..<n {
    let i = rng.int(out.length())
    out[i] = out[i] + 1 + rng.int(50)
  }
  out
}

///|
/// Every seed checks that exchanging the inputs preserves `changed` and swaps
/// `added`/`removed`, and that the self-diff is always equal.
test "property: symmetric diff over random duplicate samples" {
  for seed in 0..<1000 {
    let rng = Rng::new(seed.to_int64())
    let size = 1 + seed % 6
    let base : Array[Int32] = []
    for _ in 0..<size {
      base.push(1 + rng.int(20))
    }
    let a = samples_fixture(base)
    let b = samples_fixture(mutate(base, rng, 1 + seed % 3))
    let ab = diff(a, b)
    let ba = diff(b, a)
    assert_eq(ab.changed, ba.changed)
    assert_eq(ab.added, ba.removed)
    assert_eq(ab.removed, ba.added)
    let self_diff = diff(a, a)
    assert_eq(self_diff.added, 0)
    assert_eq(self_diff.removed, 0)
    assert_eq(self_diff.changed, 0)
    assert_true(self_diff.equal)
  }
}

///|
/// Random round-trips preserve semantics across both wire formats.
test "property: decode(encode(A)) preserves semantics" {
  for seed in 0..<500 {
    let rng = Rng::new((seed * 7).to_int64())
    let size = 1 + seed % 5
    let values : Array[Int32] = []
    for _ in 0..<size {
      values.push(1 + rng.int(100))
    }
    let original = samples_fixture(values)
    let protobuf = decode(encode(original, Protobuf), Protobuf)
    let protojson = decode(encode(original, ProtoJson), ProtoJson)
    assert_true(verify_merge([original], protobuf).valid)
    assert_true(verify_merge([original], protojson).valid)
    assert_eq(fingerprint(original), fingerprint(protobuf))
    assert_eq(fingerprint(original), fingerprint(protojson))
  }
}

///|
/// Compact is semantics-preserving and idempotent.
test "property: compact preserves semantics and is idempotent" {
  for seed in 0..<500 {
    let rng = Rng::new((seed * 3).to_int64())
    let size = 1 + seed % 5
    let values : Array[Int32] = []
    for _ in 0..<size {
      values.push(1 + rng.int(50))
    }
    let original = samples_fixture(values)
    let once = compact(original)
    guard once.request is Some(request) else {
      fail("compact produced no request")
    }
    assert_true(verify_merge([original], request).valid)
    let twice = compact(request)
    guard twice.request is Some(second) else {
      fail("compact produced no request")
    }
    assert_true(verify_merge([request], second).valid)
    assert_eq(fingerprint(request), fingerprint(second))
  }
}

///|
/// Samples are a multiset at their level: reordering them must not change
/// verify's verdict nor the fingerprint.
test "fingerprint and verify are invariant to sample reordering" {
  let a = samples_fixture([1, 2, 3])
  let b = samples_fixture([3, 1, 2])
  assert_true(verify_merge([a], b).valid)
  assert_eq(fingerprint(a), fingerprint(b))
  // But the stack order is ordered: changing a value changes the fingerprint.
  let c = samples_fixture([1, 2, 4])
  assert_false(fingerprint(a) == fingerprint(c))
}
