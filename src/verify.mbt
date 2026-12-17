///|
priv struct Record {
  kind : String
  path : String
  values : Json
  detail : () -> Json
  key : Int32
  children : Array[Record]
  // Summary context, propagated from the enclosing resource and profile during
  // tree construction. `leaf` resolves only the innermost function name of a
  // sample's stack (a bounded label, never the full call stack) and is evaluated
  // lazily only when a summary is requested.
  service_name : String?
  profile_id : String?
  leaf : () -> String?
}

///|
#derive(Hash, Eq)
priv struct RecordKey {
  kind : String
  values : String
  children : Array[Int32]
}

///|
/// Full difference counts accumulated while comparing, independent of which
/// diagnostics survive the retention limits.
priv struct Counts {
  mut added : Int32
  mut removed : Int32
  mut changed : Int32
}

///|
fn Counts::new() -> Counts {
  { added: 0, removed: 0, changed: 0, }
}

///|
// Intern recursively resolved records across inputs and candidate. Child IDs
// encode the multiset without concatenating whole subtrees into every ancestor.
fn Record::new(
  kind : String,
  path : String,
  values : Json,
  detail : () -> Json,
  children : Array[Record],
  pool : Map[RecordKey, Int32],
  service_name : String?,
  profile_id : String?,
  leaf : () -> String?,
) -> Record {
  let keys = children.map(record => record.key)
  keys.sort()
  let identity : RecordKey = {
    kind,
    values: values.stringify(),
    children: keys,
  }
  let key = match pool.get(identity) {
    Some(existing) => existing
    None => {
      let id = pool.length()
      pool[identity] = id
      id
    }
  }
  { kind, path, values, detail, key, children, service_name, profile_id, leaf, }
}

///|
fn profile_records(
  scope : Json,
  path : String,
  semantic : Array[Array[Json]],
  full_dictionary : () -> Array[Array[Json]],
  pool : Map[RecordKey, Int32],
  service_name~ : String? = None,
) -> Array[Record] {
  entries(object(scope), "profiles").mapi((i, profile) => {
    let profile_path = "\{path}.profiles[\{i}]"
    let profile_values = expand_message(
      profile,
      Profile,
      semantic,
      exclude="samples",
    )
    let profile_id = profile_id_of(profile_values)
    let samples = entries(object(profile), "samples").mapi((j, sample) => {
      Record::new(
        "sample",
        "\{profile_path}.samples[\{j}]",
        expand_message(sample, Sample, semantic),
        () => expand_message(sample, Sample, full_dictionary()),
        [],
        pool,
        service_name,
        profile_id,
        sample_leaf(sample, full_dictionary),
      )
    })
    Record::new(
      "profile",
      profile_path,
      profile_values,
      () => {
        expand_message(profile, Profile, full_dictionary(), exclude="samples")
      },
      samples,
      pool,
      service_name,
      profile_id,
      none_leaf,
    )
  })
}

///|
fn records(
  request : Export,
  path : String,
  strict : Bool,
  semantic : Array[Array[Json]],
  pool : Map[RecordKey, Int32],
) -> Array[Record] {
  let mut expanded = None
  let full_dictionary = () => {
    match expanded {
      Some(dictionary) => dictionary
      None => {
        let full = expand_dictionary(dictionary(request))
        expanded = Some(full)
        full
      }
    }
  }
  let result : Array[Record] = []
  for i, resource in entries(request.root, "resourceProfiles") {
    let rp = "\{path}.resource_profiles[\{i}]"
    let resource_values = expand_message(
      resource,
      ResourceProfiles,
      semantic,
      exclude="scope_profiles",
    )
    let resource_detail = () => {
      expand_message(
        resource,
        ResourceProfiles,
        full_dictionary(),
        exclude="scope_profiles",
      )
    }
    let service_name = resource_service_name(resource_values)
    let scopes : Array[Record] = []
    for j, scope in entries(object(resource), "scopeProfiles") {
      let sp = "\{rp}.scope_profiles[\{j}]"
      let scope_values = expand_message(
        scope,
        ScopeProfiles,
        semantic,
        exclude="profiles",
      )
      let scope_detail = () => {
        expand_message(
          scope,
          ScopeProfiles,
          full_dictionary(),
          exclude="profiles",
        )
      }
      let profiles = profile_records(
        scope,
        sp,
        semantic,
        full_dictionary,
        pool,
        service_name~,
      )
      if strict {
        scopes.push(
          Record::new(
            "scope",
            sp,
            scope_values,
            scope_detail,
            profiles,
            pool,
            service_name,
            None,
            none_leaf,
          ),
        )
      } else {
        for profile in profiles {
          let values = Json::object({
            "resource": resource_values,
            "scope": scope_values,
            "profile": profile.values,
          })
          result.push(
            Record::new(
              "profile",
              profile.path,
              values,
              () => {
                Json::object({
                  "resource": resource_detail(),
                  "scope": scope_detail(),
                  "profile": (profile.detail)(),
                })
              },
              profile.children,
              pool,
              profile.service_name,
              profile.profile_id,
              none_leaf,
            ),
          )
        }
      }
    }
    if strict {
      result.push(
        Record::new(
          "resource",
          rp,
          resource_values,
          resource_detail,
          scopes,
          pool,
          service_name,
          None,
          none_leaf,
        ),
      )
    }
  }
  result
}

///|
/// The resource-level `service.name` attribute, used as one summary grouping
/// dimension. Returns None when the resource has no such attribute or its value
/// is not a plain string.
fn resource_service_name(resource_values : Json) -> String? {
  let resource = object(
    object(resource_values).get("resource").unwrap_or(Json::null()),
  )
  let attributes = array(resource.get("attributes").unwrap_or(Json::null()))
  for attribute in attributes {
    let item = object(attribute)
    if item.get("key") is Some(String("service.name")) {
      let value = object(item.get("value").unwrap_or(Json::null()))
      return match value.get("string_value") {
        Some(String(name)) if name != "" => Some(name)
        _ => None
      }
    }
  }
  None
}

///|
/// The expanded profile's `profile_id`, used as one summary grouping dimension.
fn profile_id_of(profile_values : Json) -> String? {
  match object(profile_values).get("profile_id") {
    Some(String(id)) if id != "" => Some(id)
    _ => None
  }
}

///|
fn none_leaf() -> String? {
  None
}

///|
/// A lazily-evaluated label for a sample's innermost (leaf) function name. Only
/// the leaf frame is resolved, never the full call stack, so each summary group
/// carries a bounded label instead of copying the stack.
fn sample_leaf(
  sample : Json,
  full_dictionary : () -> Array[Array[Json]],
) -> () -> String? {
  fn() {
    let full = full_dictionary()
    let obj = object(sample)
    let stack_index = index(obj, "stackIndex")
    guard stack_index > 0 && stack_index < full[6].length() else { return None }
    let stack = object(full[6][stack_index])
    let locations = array(stack.get("locations").unwrap_or(Json::null()))
    guard locations.length() > 0 else { return None }
    let location = object(locations[0])
    let lines = array(location.get("lines").unwrap_or(Json::null()))
    guard lines.length() > 0 else { return None }
    let line = object(lines[0])
    let function = object(line.get("function").unwrap_or(Json::null()))
    match function.get("name") {
      Some(String(name)) if name != "" => Some(name)
      _ => None
    }
  }
}

///|
fn difference(
  findings : Findings,
  expected : Record,
  actual : Record,
  suffix : String,
  left : Json,
  right : Json,
) -> Unit {
  if left.stringify() == right.stringify() {
    return
  }
  match (left, right) {
    (Object(a), Object(b)) => {
      let keys = a.keys().collect()
      for name, _ in b {
        if !a.contains(name) {
          keys.push(name)
        }
      }
      keys.sort()
      for name in keys {
        difference(
          findings,
          expected,
          actual,
          child(suffix, name),
          a.get(name).unwrap_or(Json::null()),
          b.get(name).unwrap_or(Json::null()),
        )
      }
    }
    (Array(a), Array(b)) if a.length() == b.length() =>
      for i, value in a {
        difference(findings, expected, actual, "\{suffix}[\{i}]", value, b[i])
      }
    _ =>
      findings.add({
        severity: "error",
        code: "semantic_mismatch",
        path: actual.path + suffix,
        message: "resolved \{expected.kind} value changed",
        source: Some(expected.path + suffix),
        candidate: Some(actual.path + suffix),
        expected: Some(left),
        actual: Some(right),
      })
  }
}

///|
fn[K : Hash + Eq] buckets(
  items : Array[Record],
  key : (Record) -> K?,
) -> Map[K, Array[Int32]] {
  let result : Map[K, Array[Int32]] = Map([])
  for i = items.length() - 1; i >= 0; i = i - 1 {
    if key(items[i]) is Some(value) {
      match result.get(value) {
        Some(indices) => indices.push(i)
        None => result[value] = [i]
      }
    }
  }
  result
}

///|
fn profile_identity(record : Record) -> String? {
  if record.kind != "profile" {
    return None
  }
  let values = object(record.values)
  let metadata = match values.get("profile") {
    Some(profile) => object(profile)
    None => values
  }
  match metadata.get("profile_id") {
    Some(String(id)) if id != "" => Some(id)
    _ => None
  }
}

///|
fn child_identity(record : Record) -> Array[Int32]? {
  if record.children.is_empty() {
    return None
  }
  let keys = record.children.map(child_record => child_record.key)
  keys.sort()
  Some(keys)
}

///|
fn sample_observations(record : Record) -> String? {
  if record.kind != "sample" {
    return None
  }
  let values = object(record.values)
  Some(
    Json::array([
      values.get("values").unwrap_or(Json::null()),
      values.get("timestamps_unix_nano").unwrap_or(Json::null()),
    ]).stringify(),
  )
}

///|
fn sample_context(record : Record) -> String? {
  if record.kind != "sample" {
    return None
  }
  let values = object(record.values)
  let context = ["stack", "link", "attributes", "timestamps_unix_nano"].map(name => {
    values.get(name).unwrap_or(Json::null())
  })
  Some(Json::array(context).stringify())
}

///|
fn[K : Hash + Eq] pair_unique(
  findings : Findings,
  expected : Array[Record],
  actual : Array[Record],
  key : (Record) -> K?,
  counts : Counts?,
  summary~ : SummaryCollector? = None,
) -> (Array[Record], Array[Record]) {
  if expected.is_empty() || actual.is_empty() {
    return (expected, actual)
  }
  let source_keys = buckets(expected, key)
  let candidate_keys = buckets(actual, key)
  let used = Array::make(actual.length(), false)
  let missing : Array[Record] = []
  for source in expected {
    if key(source) is Some(value) &&
      source_keys.get(value) is Some([_]) &&
      candidate_keys.get(value) is Some([i]) &&
      profile_identity(source) == profile_identity(actual[i]) {
      let candidate = actual[i]
      used[i] = true
      if source.values.stringify() != candidate.values.stringify() {
        match counts {
          Some(counted) => counted.changed += 1
          None => ()
        }
        if summary is Some(collector) {
          collector.add("changed", source)
        }
        if !findings.full() {
          difference(
            findings,
            source,
            candidate,
            "",
            (source.detail)(),
            (candidate.detail)(),
          )
        }
      }
      compare_records(
        findings,
        source.children,
        candidate.children,
        counts,
        summary~,
      )
    } else {
      missing.push(source)
    }
  }
  let extra : Array[Record] = []
  for i, candidate in actual {
    if !used[i] {
      extra.push(candidate)
    }
  }
  (missing, extra)
}

///|
fn compare_records(
  findings : Findings,
  expected : Array[Record],
  actual : Array[Record],
  counts : Counts?,
  summary~ : SummaryCollector? = None,
) -> Unit {
  let exact = buckets(actual, record => Some(record.key))
  let used = Array::make(actual.length(), false)
  let missing : Array[Record] = []
  for record in expected {
    match exact.get(record.key).bind(items => items.pop()) {
      Some(i) => used[i] = true
      None => missing.push(record)
    }
  }
  if expected.length() == actual.length() && missing.is_empty() {
    return
  }
  // The exact multiset decides the verdict. Pairing only explains differences.
  findings.valid = false
  let expected_keys = buckets(expected, record => Some(record.key))
  // Raw unmatched candidate records, before duplicate classification.
  let unmatched : Array[Record] = []
  for i, record in actual {
    if !used[i] {
      unmatched.push(record)
    }
  }
  // Pair samples with a unique shared observation (values + timestamps) before
  // classifying residual multiplicity: a duplicate sample whose stack was
  // rebound (observations unchanged) still receives field-level localization
  // instead of being reported as a plain missing/added occurrence.
  let (missing, unmatched) = pair_unique(
    findings,
    missing,
    unmatched,
    sample_observations,
    counts,
    summary~,
  )
  // Count identities before exact matches are removed. A repeated Profile ID
  // must not become a reliable anchor solely because one occurrence matched
  // exactly, so IDs require unique occurrence on both *full* sides. Values,
  // child identity, observations and context only need to be unique within the
  // residual multiset (after exact matches and duplicate excess are removed),
  // which preserves precise field-level localization for a swapped stack.
  let source_ids = buckets(expected, profile_identity)
  let candidate_ids = buckets(actual, profile_identity)
  // Symmetric extra-duplicate classification: a full-identity key present on
  // both sides with different multiplicity is an extra occurrence, not a
  // changed pair. Source-side excess -> removed, candidate-side excess -> added.
  let extra : Array[Record] = []
  for record in unmatched {
    if expected_keys.get(record.key) is Some(indices) {
      match counts {
        Some(counted) => counted.added += 1
        None => ()
      }
      if summary is Some(collector) {
        collector.add("added", record)
      }
      findings.add_detailed(
        "error",
        {
          severity: "error",
          code: "duplicate_record",
          path: record.path,
          message: "extra occurrence of an expected \{record.kind}",
          source: Some(expected[indices[0]].path),
          candidate: Some(record.path),
          expected: None,
          actual: None,
        },
        fn(skeleton) { { ..skeleton, actual: Some((record.detail)()), } },
      )
    } else {
      extra.push(record)
    }
  }
  let actual_keys = buckets(actual, record => Some(record.key))
  let pure_missing : Array[Record] = []
  for record in missing {
    if actual_keys.get(record.key) is Some(indices) {
      match counts {
        Some(counted) => counted.removed += 1
        None => ()
      }
      if summary is Some(collector) {
        collector.add("removed", record)
      }
      findings.add_detailed(
        "error",
        {
          severity: "error",
          code: "missing_record",
          path: record.path,
          message: "missing \{record.kind} occurrence",
          source: Some(record.path),
          candidate: Some(actual[indices[0]].path),
          expected: None,
          actual: None,
        },
        fn(skeleton) { { ..skeleton, expected: Some((record.detail)()), } },
      )
    } else {
      pure_missing.push(record)
    }
  }
  let (missing, extra) = pair_unique(
    findings,
    pure_missing,
    extra,
    record => {
      if profile_identity(record) is Some(id) &&
        source_ids.get(id) is Some([_]) &&
        candidate_ids.get(id) is Some([_]) {
        Some(id)
      } else {
        None
      }
    },
    counts,
    summary~,
  )
  let (missing, extra) = pair_unique(
    findings,
    missing,
    extra,
    record => Some(record.values.stringify()),
    counts,
    summary~,
  )
  let (missing, extra) = pair_unique(
    findings,
    missing,
    extra,
    child_identity,
    counts,
    summary~,
  )
  let (residual, extra) = pair_unique(
    findings,
    missing,
    extra,
    sample_context,
    counts,
    summary~,
  )
  for record in residual {
    match counts {
      Some(counted) => counted.removed += 1
      None => ()
    }
    if summary is Some(collector) {
      collector.add("removed", record)
    }
    findings.add_detailed(
      "error",
      {
        severity: "error",
        code: "missing_record",
        path: record.path,
        message: "missing \{record.kind} occurrence",
        source: Some(record.path),
        candidate: None,
        expected: None,
        actual: None,
      },
      fn(skeleton) { { ..skeleton, expected: Some((record.detail)()), } },
    )
  }
  for record in extra {
    match counts {
      Some(counted) => counted.added += 1
      None => ()
    }
    if summary is Some(collector) {
      collector.add("added", record)
    }
    findings.add_detailed(
      "error",
      {
        severity: "error",
        code: "added_record",
        path: record.path,
        message: "unexpected \{record.kind} occurrence",
        source: None,
        candidate: Some(record.path),
        expected: None,
        actual: None,
      },
      fn(skeleton) { { ..skeleton, actual: Some((record.detail)()), } },
    )
  }
}

///|
/// Compare a candidate with independently expanded inputs as multisets. Strict grouping
/// also preserves resource and scope container occurrences, including empty containers.
fn verify_core(
  inputs : Array[Export],
  candidate : Export,
  strict_grouping : Bool,
  limits : Limits,
  max_diagnostic_bytes : Int64,
  counts : Counts?,
  input_label~ : String = "input",
  candidate_label~ : String = "candidate",
  summary~ : SummaryCollector? = None,
) -> (Validation, Bool) {
  let findings = Findings::new(limits~, max_diagnostic_bytes~)
  let dictionary_keys = dictionary_pool()
  let projected = inputs.mapi((i, input) => {
    check_request(
      input,
      limits,
      "\{input_label}[\{i}]",
      findings,
      pool=dictionary_keys,
    )
  })
  let candidate_projection = check_request(
    candidate,
    limits,
    candidate_label,
    findings,
    pool=dictionary_keys,
  )
  if !findings.valid {
    return (findings.result(), false)
  }
  let expected : Array[Record] = []
  let pool : Map[RecordKey, Int32] = Map([])
  for i, input in inputs {
    expected.push_iter(
      records(
        input,
        "\{input_label}[\{i}]",
        strict_grouping,
        projected[i],
        pool,
      ).iter(),
    )
  }
  compare_records(
    findings,
    expected,
    records(
      candidate, candidate_label, strict_grouping, candidate_projection, pool,
    ),
    counts,
    summary~,
  )
  (findings.result(), true)
}

///|
/// Compare a candidate with independently expanded inputs as multisets. Strict grouping
/// also preserves resource and scope container occurrences, including empty containers.
pub fn verify_merge(
  inputs : Array[Export],
  candidate : Export,
  strict_grouping~ : Bool = true,
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
) -> Validation {
  verify_core(
    inputs,
    candidate,
    strict_grouping,
    limits,
    max_diagnostic_bytes,
    None,
  ).0
}
