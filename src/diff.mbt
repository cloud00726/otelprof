///|
#derive(ToJson)
pub(all) struct Diff {
  equal : Bool
  complete : Bool
  added : Int32
  removed : Int32
  changed : Int32
  diagnostics : Array[Diagnostic]
  omitted_diagnostics : Int32
  summary : Summary?
}

///|
/// Compare two profiles semantically. Each file's dictionary is expanded
/// independently, so renumbered or reordered dictionary entries never count as
/// changes; only records that were added, removed, or changed are reported.
///
/// Full counts are accumulated while comparing and stay accurate regardless of
/// `--max-diagnostics` or `--max-diagnostic-bytes`: extra occurrences of an
/// expected record count as added, source occurrences missing from the
/// candidate count as removed, and each reliably paired record with changed
/// semantics counts once as changed even when several fields differ. Added or
/// removed groups count as one occurrence at their own level; their children
/// are not counted separately. When the comparison cannot finish (undecodable,
/// structurally invalid or over-budget input), `complete` is false and the
/// counts are not meaningful.
pub fn diff(
  before : Export,
  after : Export,
  strict_grouping~ : Bool = true,
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
  summary~ : Bool = false,
  top~ : Int32 = 10,
) -> Diff {
  let counts = Counts::new()
  let collector = if summary { Some(SummaryCollector::new()) } else { None }
  let (verdict, complete) = verify_core(
    [before],
    after,
    strict_grouping,
    limits,
    max_diagnostic_bytes,
    Some(counts),
    input_label="before",
    candidate_label="after",
    summary=collector,
  )
  {
    equal: verdict.valid,
    complete,
    added: counts.added,
    removed: counts.removed,
    changed: counts.changed,
    diagnostics: verdict.diagnostics,
    omitted_diagnostics: verdict.omitted_diagnostics,
    summary: collector.map(c => c.result(top, complete)),
  }
}
