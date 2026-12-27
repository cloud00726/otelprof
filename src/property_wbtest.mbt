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

///|
/// Independent groups, including repeated exports, must survive merge and
/// serialization. Replacing a single sample must break semantic equivalence.
test "property: merge retains multiplicities and detects a changed sample" {
  for seed in 0..<128 {
    let rng = Rng::new(seed.to_int64())
    let x = rng.int(5)
    let y = rng.int(7)
    let first = samples_fixture([x, x, y])
    let second = samples_fixture([y, x])
    let inputs = [first, second, first]
    let merged = merge(inputs).request.unwrap()
    assert_eq(statistics(merged).samples, 8)
    let wire = if seed % 2 == 0 { Protobuf } else { ProtoJson }
    let candidate = decode(encode(merged, wire), wire)
    assert_true(verify_merge(inputs, candidate).valid)
    assert_true(!verify_merge([first, second], candidate).valid)
    let changed = samples_fixture([x, x, y + 1])
    assert_true(!verify_merge([first, second, changed], candidate).valid)
  }
}

///|
/// Insert unreachable strings ahead of every referenced string. Remap the
/// indices independently of the library, then deliberately leave one stale.
test "property: dictionary shifts preserve meaning only with remapped references" {
  for seed in 0..<128 {
    let rng = Rng::new(seed.to_int64())
    let offset = 1 + rng.int(15)
    let value = rng.int(500)
    let source = samples_fixture([value])
    let padding = StringBuilder()
    for i in 0..<offset {
      padding.write_string(",\"unused-\{i}\"")
    }
    let shifted = fn(index : Int32) raise {
      let body =
        $|{"dictionary":{"stringTable":[""\{padding.to_string()},"key","cpu","ns"],"attributeTable":[{},{"keyStrindex":\{offset+1},"value":{}}],"mappingTable":[{}],"functionTable":[{},{"nameStrindex":\{index}}],"linkTable":[{}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":\{offset+2},"unitStrindex":\{offset+3}},"samples":[{"stackIndex":1,"values":[\{value}]}]}]}]}]}
      decode(@utf8.encode(body), ProtoJson)
    }
    let ok = shifted(offset + 2)
    assert_true(verify_merge([source], ok).valid)
    assert_eq(fingerprint(source), fingerprint(ok))
    let stale = shifted(2)
    assert_true(validate(stale).valid)
    assert_true(!verify_merge([source], stale).valid)
    let short = compact(ok).request.unwrap()
    assert_eq(
      encode(short, Protobuf),
      encode(compact(short).request.unwrap(), Protobuf),
    )
  }
}

///|
test "property: summary reconciles under random diagnostic and top budgets" {
  for seed in 0..<128 {
    let rng = Rng::new(seed.to_int64())
    let values = [rng.int(9), rng.int(9), rng.int(9)]
    let a = samples_fixture(values)
    let b = samples_fixture(mutate(values, rng, 1 + rng.int(3)))
    let full = diff(a, b)
    let limited = diff(
      a,
      b,
      summary=true,
      top=1 + rng.int(3),
      max_diagnostic_bytes=(1 + rng.int(300)).to_int64(),
    )
    let s = limited.summary.unwrap()
    assert_true(s.complete && limited.complete && !limited.equal)
    let mut added = s.remaining_added
    let mut removed = s.remaining_removed
    let mut changed = s.remaining_changed
    for g in s.groups {
      added += g.added
      removed += g.removed
      changed += g.changed
    }
    assert_eq(added, full.added)
    assert_eq(removed, full.removed)
    assert_eq(changed, full.changed)
  }
}
