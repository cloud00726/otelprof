///|
/// Diff summary: aggregates the comparison's change events into per-group
/// added/removed/changed occurrence counts, grouped by resource `service.name`,
/// profile id, a bounded leaf call-stack label and the record level. The
/// summary is built directly from the comparator's events, never reconstructed
/// from retained diagnostics, so a tiny diagnostic budget cannot distort it.
///
/// Memory bound: the collector keeps one accumulator per DISTINCT group, so in
/// the worst case (every changed record is its own group) it holds O(changed)
/// entries. Each entry stores only a bounded stack label (the innermost
/// function name) and three counts, never a full call stack.

///|
#derive(Hash, Eq)
priv struct SummaryKey {
  service : String
  profile : String
  stack : String
  level : String
}

///|
priv struct SummaryAcc {
  mut added : Int32
  mut removed : Int32
  mut changed : Int32
}

///|
#derive(ToJson)
pub(all) struct SummaryGroup {
  service_name : String?
  profile_id : String?
  stack : String?
  level : String
  added : Int32
  removed : Int32
  changed : Int32
}

///|
#derive(ToJson)
pub(all) struct Summary {
  top : Int32
  complete : Bool
  total_groups : Int32
  remaining_groups : Int32
  remaining_added : Int32
  remaining_removed : Int32
  remaining_changed : Int32
  groups : Array[SummaryGroup]
}

///|
priv struct SummaryCollector {
  groups : Map[SummaryKey, SummaryAcc]
}

///|
fn SummaryCollector::new() -> SummaryCollector {
  { groups: Map([]), }
}

///|
/// Record one change event for `record`. `change` is "added", "removed" or
/// "changed". The leaf stack label is resolved lazily and only for samples.
fn SummaryCollector::add(
  self : SummaryCollector,
  change : String,
  record : Record,
) -> Unit {
  let level = record.kind
  let stack = if level == "sample" { (record.leaf)().unwrap_or("") } else { "" }
  let key : SummaryKey = {
    service: record.service_name.unwrap_or(""),
    profile: record.profile_id.unwrap_or(""),
    stack,
    level,
  }
  match self.groups.get(key) {
    Some(acc) => {
      if change == "added" {
        acc.added += 1
      } else if change == "removed" {
        acc.removed += 1
      } else if change == "changed" {
        acc.changed += 1
      }
      self.groups[key] = acc
    }
    None =>
      self.groups[key] = {
        added: if change == "added" {
          1
        } else {
          0
        },
        removed: if change == "removed" {
          1
        } else {
          0
        },
        changed: if change == "changed" {
          1
        } else {
          0
        },
      }
  }
}

///|
fn empty_to_none(text : String) -> String? {
  if text == "" {
    None
  } else {
    Some(text)
  }
}

///|
fn to_group(
  entry : (String, String, String, String, Int32, Int32, Int32),
) -> SummaryGroup {
  {
    service_name: empty_to_none(entry.0),
    profile_id: empty_to_none(entry.1),
    stack: empty_to_none(entry.2),
    level: entry.3,
    added: entry.4,
    removed: entry.5,
    changed: entry.6,
  }
}

///|
/// Produce the top-N groups ordered by total occurrence count, then by
/// (service, profile, stack, level) for a stable tie-break.
fn SummaryCollector::result(
  self : SummaryCollector,
  top : Int32,
  complete : Bool,
) -> Summary {
  let entries : Array[(String, String, String, String, Int32, Int32, Int32)] = []
  for key, acc in self.groups {
    entries.push(
      (
        key.service,
        key.profile,
        key.stack,
        key.level,
        acc.added,
        acc.removed,
        acc.changed,
      ),
    )
  }
  entries.sort_by((a, b) => {
    let total_a = a.4 + a.5 + a.6
    let total_b = b.4 + b.5 + b.6
    if total_a != total_b {
      total_b.compare(total_a)
    } else {
      let by_service = a.0.compare(b.0)
      if by_service != 0 {
        by_service
      } else {
        let by_profile = a.1.compare(b.1)
        if by_profile != 0 {
          by_profile
        } else {
          let by_stack = a.2.compare(b.2)
          if by_stack != 0 {
            by_stack
          } else {
            a.3.compare(b.3)
          }
        }
      }
    }
  })
  let total = entries.length()
  let cap = if top < 0 { 0 } else { top }
  let limit = cap.min(total)
  let groups = entries[:limit].map(to_group)
  let mut remaining_added = 0
  let mut remaining_removed = 0
  let mut remaining_changed = 0
  for entry in entries[limit:] {
    remaining_added += entry.4
    remaining_removed += entry.5
    remaining_changed += entry.6
  }
  {
    top: cap,
    complete,
    total_groups: total,
    remaining_groups: total - limit,
    remaining_added,
    remaining_removed,
    remaining_changed,
    groups,
  }
}
