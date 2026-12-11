///|
pub(all) struct CompactResult {
  request : Export?
  validation : Validation
  removed : Map[String, Int32]
}

///|
fn reachable_dictionary(
  request : Export,
  dict : Array[Array[Json]],
) -> Array[Array[Bool]] {
  let reachable = dict.map(items => Array::make(items.length(), false))
  let pending : Array[(Int32, Int32)] = []
  let visit = (value, kind) => {
    walk_refs(value, kind, "", (_, _, _) => (), (table, index, _, _) => {
      if index != 0 && !reachable[table][index] {
        reachable[table][index] = true
        pending.push((table, index))
      }
    })
  }
  visit(Json::object(request.root), ExportProfilesServiceRequest)
  while pending.pop() is Some((table, index)) {
    if tables[table].kind is Some(kind) {
      visit(dict[table][index], kind)
    }
  }
  reachable
}

///|
/// Remove unreachable dictionary rows while preserving the original order of
/// retained rows, all sentinels, and every resource, scope, profile and sample.
pub fn compact(
  request : Export,
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
) -> CompactResult {
  let findings = Findings::new(limits~, max_diagnostic_bytes~)
  ignore(check_request(request, limits, "input[0]", findings))
  let removed : Map[String, Int32] = Map([])
  if !findings.valid {
    return { request: None, validation: findings.result(), removed, }
  }
  let dict = dictionary(request)
  let live = reachable_dictionary(request, dict)
  let mut changed = false
  let indices = dict.mapi((t, rows) => {
    let mut next = 0
    let indices = rows.mapi((i, _) => {
      if i == 0 || live[t][i] {
        let index = next
        next += 1
        index
      } else {
        -1
      }
    })
    let count = rows.length() - next
    removed[tables[t].snake] = count
    changed = changed || count > 0
    indices
  })
  if !changed {
    return { request: Some(request), validation: findings.result(), removed, }
  }
  let packed = dict.mapi((t, rows) => {
    let retained : Array[Json] = []
    for i, row in rows {
      if indices[t][i] < 0 {
        continue
      }
      retained.push(
        match tables[t].kind {
          Some(kind) if i > 0 => remap_message(row, kind, indices)
          _ => row
        },
      )
    }
    retained
  })
  let resources = entries(request.root, "resourceProfiles").map(resource => {
    remap_message(resource, ResourceProfiles, indices)
  })
  let result = export_with_dictionary(resources, packed)
  ignore(check_request(result, limits, "output", findings))
  {
    request: if findings.valid {
      Some(result)
    } else {
      None
    },
    validation: findings.result(),
    removed,
  }
}
