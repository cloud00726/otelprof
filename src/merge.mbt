///|
#derive(ToJson)
pub(all) struct Batch {
  source : Int32
  output_resource_start : Int32
  statistics : Statistics
}

///|
pub(all) struct MergeResult {
  request : Export?
  validation : Validation
  batches : Array[Batch]
  statistics : Statistics?
}

///|
fn remap_message(
  value : Json,
  kind : MessageKind,
  indices : Array[Array[Int32]],
) -> Json {
  let obj = object(value)
  let result : Map[String, Json] = Map([])
  for field in fields(kind) {
    guard obj.get(field.camel) is Some(item) else { continue }
    result[field.camel] = match reference_table(field) {
      Some(table) if field.repeated =>
        Json::array(array(item).map(n => Json(indices[table][json_index(n)])))
      Some(table) => Json(indices[table][json_index(item)])
      None =>
        match field.shape {
          Message(nested) if field.repeated =>
            Json::array(
              array(item).map(record => remap_message(record, nested, indices)),
            )
          Message(nested) => remap_message(item, nested, indices)
          _ => item
        }
    }
  }
  Json::object(result)
}

///|
/// Merge validated inputs in source order. Each batch's resource offset plus its
/// original resource/scope/profile/sample coordinates identifies its output record.
pub fn merge(
  inputs : Array[Export],
  limits~ : Limits = Limits::default(),
  max_diagnostic_bytes~ : Int64 = 1048576L,
) -> MergeResult {
  let findings = Findings::new(limits~, max_diagnostic_bytes~)
  let pool = dictionary_pool()
  let projections = inputs.mapi((i, input) => {
    check_request(input, limits, "input[\{i}]", findings, pool~)
  })
  if !findings.valid {
    return {
      request: None,
      validation: findings.result(),
      batches: [],
      statistics: None,
    }
  }
  let output = tables.iter().map(table => [sentinel(table)]).collect()
  let indexes : Array[Map[String, Int32]] = tables
    .iter()
    .map(_ => Map([]))
    .collect()
  indexes[0]["\"\""] = 0
  let mut total = tables.length().to_int64()
  let resources : Array[Json] = []
  let batches : Array[Batch] = []
  for i, input in inputs {
    let dict = dictionary(input)
    let semantic = projections[i]
    let mapping : Array[Array[Int32]] = tables.iter().map(_ => [0]).collect()
    for t, table in tables {
      for n = 1; n < dict[t].length(); n = n + 1 {
        let key = semantic[t][n].stringify()
        let target = match indexes[t].get(key) {
          Some(existing) => existing
          None => {
            if total >= limits.max_dictionary_entries.to_int64() {
              findings.error(
                "dictionary_limit",
                "output.dictionary",
                "merged dictionary would exceed \{limits.max_dictionary_entries} entries",
              )
              return {
                request: None,
                validation: findings.result(),
                batches,
                statistics: None,
              }
            }
            let new_index = output[t].length()
            let item = match table.kind {
              Some(kind) => remap_message(dict[t][n], kind, mapping)
              None => dict[t][n]
            }
            indexes[t][key] = new_index
            output[t].push(item)
            total += 1
            new_index
          }
        }
        mapping[t].push(target)
      }
    }
    batches.push({
      source: i,
      output_resource_start: resources.length(),
      statistics: statistics(input),
    })
    for resource in entries(input.root, "resourceProfiles") {
      resources.push(remap_message(resource, ResourceProfiles, mapping))
    }
  }
  let request = export_with_dictionary(resources, output)
  ignore(check_request(request, limits, "output", findings))
  {
    request: if findings.valid {
      Some(request)
    } else {
      None
    },
    validation: findings.result(),
    batches,
    statistics: Some(statistics(request)),
  }
}
