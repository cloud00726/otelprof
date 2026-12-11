///|
#derive(ToJson)
pub(all) struct Diff {
  equal : Bool
  added : Int32
  removed : Int32
  changed : Int32
  diagnostics : Array[Diagnostic]
  omitted_diagnostics : Int32
}

///|
/// Compare two profiles semantically. Each file's dictionary is expanded
/// independently, so renumbered or reordered dictionary entries never count as
/// changes; only records that were added, removed, or changed are reported.
pub fn diff(
  before : Export,
  after : Export,
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
) -> Diff {
  let verdict = verify_merge(
    [before],
    after,
    limits~,
    max_diagnostic_bytes~,
  )
  let mut added = 0
  let mut removed = 0
  let mut changed = 0
  for d in verdict.diagnostics {
    match d.code {
      "added_record" => added += 1
      "missing_record" => removed += 1
      "semantic_mismatch" => changed += 1
      _ => ()
    }
  }
  {
    equal: verdict.valid,
    added,
    removed,
    changed,
    diagnostics: verdict.diagnostics,
    omitted_diagnostics: verdict.omitted_diagnostics,
  }
}
