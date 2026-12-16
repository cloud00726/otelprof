///|
/// Hierarchical semantic fingerprint.
///
/// The export is fully dictionary-resolved (each reference replaced by the
/// referenced content), same-level records are sorted as a multiset, and the
/// result is canonical-encoded then hashed with SHA-256.  Renumbered or
/// reordered dictionaries, record reordering, and Protobuf/ProtoJSON encoding
/// differences therefore yield the same digest, while any semantic change flips
/// it with overwhelming probability.  A fingerprint is only an inequality
/// oracle: authoritative equivalence still comes from `verify_merge`.

///|
fn c_u8(buf : Array[Byte], v : Int32) -> Unit {
  buf.push((v & 0xff).to_byte())
}

///|
fn c_u64(buf : Array[Byte], v : UInt64) -> Unit {
  for i = 7; i >= 0; i = i - 1 {
    buf.push(((v >> (i * 8)) & 0xff).to_byte())
  }
}

///|
fn c_len(buf : Array[Byte], data : Bytes) -> Unit {
  c_u64(buf, data.length().to_uint64())
  for b in data {
    buf.push(b)
  }
}

///|
fn c_str(buf : Array[Byte], s : String) -> Unit {
  c_len(buf, @utf8.encode(s))
}

///|
fn c_double(buf : Array[Byte], d : Double) -> Unit {
  // Normalize NaN to a fixed quiet NaN; -0.0 stays distinct from 0.0.
  let bits = if d.is_nan() {
    0x7ff8000000000000UL
  } else {
    d.reinterpret_as_uint64()
  }
  c_u64(buf, bits)
}

///|
fn canonical(buf : Array[Byte], json : Json) -> Unit {
  match json {
    Null => c_u8(buf, 0)
    True => {
      c_u8(buf, 1)
      c_u8(buf, 1)
    }
    False => {
      c_u8(buf, 1)
      c_u8(buf, 0)
    }
    Number(number, repr~) =>
      match repr {
        Some(text) if text != "" => {
          c_u8(buf, 2)
          c_str(buf, text)
        }
        _ => {
          c_u8(buf, 3)
          c_double(buf, number)
        }
      }
    String(text) => {
      c_u8(buf, 4)
      c_str(buf, text)
    }
    Array(items) => {
      c_u8(buf, 5)
      c_u64(buf, items.length().to_uint64())
      for item in items {
        canonical(buf, item)
      }
    }
    Object(obj) => {
      c_u8(buf, 6)
      let keys = obj.keys().collect()
      keys.sort()
      c_u64(buf, keys.length().to_uint64())
      for key in keys {
        c_str(buf, key)
        canonical(buf, obj[key])
      }
    }
  }
}

///|
fn canonical_bytes(value : Json) -> Bytes {
  let buf : Array[Byte] = []
  canonical(buf, value)
  Bytes::from_array(buf)
}

///|
fn compare_bytes(a : Bytes, b : Bytes) -> Int32 {
  a.compare(b)
}

///|
fn resolved_members(request : Export, relaxed : Bool) -> Array[Json] {
  let semantic = expand_dictionary(dictionary(request))
  let out : Array[Json] = []
  if relaxed {
    for resource in entries(request.root, "resourceProfiles") {
      let resource_values = expand_message(
        resource,
        ResourceProfiles,
        semantic,
        exclude="scope_profiles",
      )
      for scope in entries(object(resource), "scopeProfiles") {
        let scope_values = expand_message(
          scope,
          ScopeProfiles,
          semantic,
          exclude="profiles",
        )
        for profile in entries(object(scope), "profiles") {
          out.push(
            Json::object({
              "resource": resource_values,
              "scope": scope_values,
              "profile": expand_message(profile, Profile, semantic),
            }),
          )
        }
      }
    }
  } else {
    for resource in entries(request.root, "resourceProfiles") {
      out.push(expand_message(resource, ResourceProfiles, semantic))
    }
  }
  out
}

///|
/// Sort the unordered container arrays (scope_profiles, profiles, samples) that
/// `verify` treats as multisets, so a same-level reordering never changes the
/// fingerprint. Ordered leaf data (stack frames, value columns, timestamps)
/// keeps its order.
fn sort_containers(json : Json) -> Json {
  match json {
    Object(obj) => {
      let out : Map[String, Json] = Map([])
      for key, value in obj {
        let processed = match key {
          "scope_profiles" | "profiles" | "samples" =>
            Json::array(sorted_values(array(value).map(sort_containers)))
          _ => sort_containers(value)
        }
        out[key] = processed
      }
      Json::object(out)
    }
    Array(items) => Json::array(items.map(sort_containers))
    _ => json
  }
}

///|
/// Compute the semantic fingerprint of an export.
pub fn fingerprint(request : Export, relaxed~ : Bool = false) -> String {
  let members = resolved_members(request, relaxed).map(sort_containers)
  let encoded = members.map(canonical_bytes)
  encoded.sort_by(compare_bytes)
  let buf : Array[Byte] = []
  for b in @utf8.encode("otelprof-fingerprint") {
    buf.push(b)
  }
  buf.push(b'\x00')
  buf.push(b'\x01')
  buf.push(b'\x00')
  for b in @utf8.encode(if relaxed { "relaxed" } else { "strict" }) {
    buf.push(b)
  }
  buf.push(b'\x00')
  for item in encoded {
    c_len(buf, item)
  }
  sha256_hex(Bytes::from_array(buf))
}
