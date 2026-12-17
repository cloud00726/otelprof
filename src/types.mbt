///|
pub let protocol_baseline : String = "opentelemetry-proto/v1.10.0 (profiles/v1development)"

///|
#derive(Eq, Debug)
pub(all) enum Format {
  Protobuf
  ProtoJson
}

///|
pub(all) struct Limits {
  max_input_bytes : Int32
  max_dictionary_entries : Int32
  max_diagnostics : Int32
}

///|
pub fn Limits::default() -> Limits {
  {
    max_input_bytes: 64 * 1024 * 1024,
    max_dictionary_entries: 1000000,
    max_diagnostics: 200,
  }
}

///|
#derive(ToJson)
pub(all) struct Diagnostic {
  severity : String
  code : String
  path : String
  message : String
  source : String?
  candidate : String?
  expected : Json?
  actual : Json?
}

///|
pub(all) suberror ProfileError {
  Structural(Diagnostic)
  FormatError(Diagnostic)
}

///|
pub fn ProfileError::diagnostic(self : ProfileError) -> Diagnostic {
  match self {
    Structural(d) | FormatError(d) => d
  }
}

///|
fn diagnostic(
  severity : String,
  code : String,
  path : String,
  message : String,
) -> Diagnostic {
  {
    severity,
    code,
    path,
    message,
    source: None,
    candidate: None,
    expected: None,
    actual: None,
  }
}

///|
fn incompatible(code : String, path : String, message : String) -> ProfileError {
  FormatError(diagnostic("error", code, path, message))
}

///|
fn invalid(code : String, path : String, message : String) -> ProfileError {
  Structural(diagnostic("error", code, path, message))
}

///|
struct Export {
  root : Map[String, Json]
}

///|
#derive(ToJson)
pub(all) struct Validation {
  valid : Bool
  diagnostics : Array[Diagnostic]
  omitted_diagnostics : Int32
}

///|
pub struct Findings {
  items : Array[Diagnostic]
  limit : Int32
  byte_limit : Int64
  sizes : Array[Int64]
  mut used : Int64
  mut valid : Bool
  mut omitted : Int32
}

///|
/// Create a bounded diagnostic collector that prioritizes errors over warnings.
pub fn Findings::new(
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
) -> Findings {
  {
    items: [],
    limit: limits.max_diagnostics.max(1),
    byte_limit: max_diagnostic_bytes.max(0L),
    sizes: [],
    used: 0L,
    valid: true,
    omitted: 0,
  }
}

///|
/// Add a diagnostic, evicting the oldest warning if necessary to retain an error.
pub fn Findings::add(self : Findings, item : Diagnostic) -> Unit {
  let error = item.severity == "error"
  if error {
    self.valid = false
  }
  let warning = if error {
    self.items.search_by(existing => existing.severity == "warning")
  } else {
    None
  }
  if self.items.length() >= self.limit && warning is None {
    self.omitted += 1
    return
  }
  let size = @utf8.encode(Json(item).stringify()).length().to_int64()
  if warning is Some(i) &&
    (self.items.length() >= self.limit || size > self.byte_limit - self.used) &&
    size <= self.byte_limit - self.used + self.sizes[i] {
    let _ = self.items.remove(i)
    self.used -= self.sizes.remove(i)
    self.omitted += 1
  }
  if self.items.length() < self.limit && size <= self.byte_limit - self.used {
    self.items.push(item)
    self.sizes.push(size)
    self.used += size
  } else {
    self.omitted += 1
  }
}

///|
/// Add a diagnostic lazily: `make` runs only when the item can still be
/// retained.  The count and byte budgets are pre-checked with the severity so
/// that, once the budget is exhausted (and no warning can be evicted in favour
/// of an error), the expensive `detail` expansion inside `make` is skipped
/// entirely and the occurrence is only counted as omitted.
pub fn Findings::add_lazy(
  self : Findings,
  severity : String,
  make : () -> Diagnostic,
) -> Unit {
  let error = severity == "error"
  if error {
    self.valid = false
  }
  let warning = if error {
    self.items.search_by(existing => existing.severity == "warning")
  } else {
    None
  }
  if self.items.length() >= self.limit && warning is None {
    self.omitted += 1
    return
  }
  if self.used >= self.byte_limit && warning is None {
    self.omitted += 1
    return
  }
  let item = make()
  let size = @utf8.encode(Json(item).stringify()).length().to_int64()
  if warning is Some(i) &&
    (self.items.length() >= self.limit || size > self.byte_limit - self.used) &&
    size <= self.byte_limit - self.used + self.sizes[i] {
    let _ = self.items.remove(i)
    self.used -= self.sizes.remove(i)
    self.omitted += 1
  }
  if self.items.length() < self.limit && size <= self.byte_limit - self.used {
    self.items.push(item)
    self.sizes.push(size)
    self.used += size
  } else {
    self.omitted += 1
  }
}

///|
/// Add a diagnostic whose expensive `expected`/`actual` fields are computed
/// lazily. `skeleton` is built eagerly and must be cheap (no full-dictionary
/// expansion); `enrich` fills in the expensive fields only when the skeleton can
/// still be retained.
///
/// The fast path is provably correct: the skeleton is a prefix of the enriched
/// diagnostic's encoding (enrichment only adds `expected`/`actual`), so when the
/// skeleton alone already exceeds the remaining byte budget and no warning can
/// be evicted to reclaim space, no enrichment can fit and `enrich` is skipped.
/// A single oversized diagnostic is therefore never used to judge later, smaller
/// diagnostics — each candidate is still checked by its own skeleton size.
pub fn Findings::add_detailed(
  self : Findings,
  severity : String,
  skeleton : Diagnostic,
  enrich : (Diagnostic) -> Diagnostic,
) -> Unit {
  let error = severity == "error"
  if error {
    self.valid = false
  }
  let warning = if error {
    self.items.search_by(existing => existing.severity == "warning")
  } else {
    None
  }
  if self.items.length() >= self.limit && warning is None {
    self.omitted += 1
    return
  }
  let skeleton_size = @utf8.encode(Json(skeleton).stringify())
    .length()
    .to_int64()
  if warning is None && skeleton_size > self.byte_limit - self.used {
    self.omitted += 1
    return
  }
  let item = enrich(skeleton)
  let size = @utf8.encode(Json(item).stringify()).length().to_int64()
  if warning is Some(i) &&
    (self.items.length() >= self.limit || size > self.byte_limit - self.used) &&
    size <= self.byte_limit - self.used + self.sizes[i] {
    let _ = self.items.remove(i)
    self.used -= self.sizes.remove(i)
    self.omitted += 1
  }
  if self.items.length() < self.limit && size <= self.byte_limit - self.used {
    self.items.push(item)
    self.sizes.push(size)
    self.used += size
  } else {
    self.omitted += 1
  }
}

///|
/// Conservative "no error diagnostic can possibly be retained" predicate, used
/// to skip the expensive full-dictionary expansion for a whole record.  An
/// error can evict a warning to reclaim either budget, so it is only full when
/// no warning remains and at least one budget is exhausted.
pub fn Findings::full(self : Findings) -> Bool {
  let has_warning = self.items.any(item => item.severity == "warning")
  !has_warning &&
  (self.items.length() >= self.limit || self.used >= self.byte_limit)
}

///|
/// Merge a Validation result into this diagnostic collector.
pub fn Findings::merge(self : Findings, validation : Validation) -> Unit {
  for item in validation.diagnostics {
    self.add(item)
  }
  self.omitted += validation.omitted_diagnostics
  if !validation.valid {
    self.valid = false
  }
}

///|
fn Findings::error(
  self : Findings,
  code : String,
  path : String,
  message : String,
) -> Unit {
  self.add(diagnostic("error", code, path, message))
}

///|
fn Findings::warning(
  self : Findings,
  code : String,
  path : String,
  message : String,
) -> Unit {
  self.add(diagnostic("warning", code, path, message))
}

///|
/// Return the collected Validation snapshot.
pub fn Findings::result(self : Findings) -> Validation {
  {
    valid: self.valid,
    diagnostics: self.items,
    omitted_diagnostics: self.omitted,
  }
}

///|
fn child(path : String, name : String) -> String {
  "\{path}.\{name}"
}

///|
fn object(json : Json) -> Map[String, Json] {
  guard json is Object(obj) else { return Map([]) }
  obj
}

///|
fn array(json : Json) -> Array[Json] {
  guard json is Array(items) else { return [] }
  items
}

///|
fn entries(obj : Map[String, Json], name : String) -> Array[Json] {
  array(obj.get(name).unwrap_or(Json::null()))
}

///|
fn index(obj : Map[String, Json], name : String) -> Int32 {
  guard obj.get(name) is Some(Number(number, ..)) else { return 0 }
  number.to_int()
}

///|
fn string_value(obj : Map[String, Json], name : String) -> String {
  guard obj.get(name) is Some(String(value)) else { return "" }
  value
}
