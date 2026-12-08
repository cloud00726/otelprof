///|
fn semantic_field(field : Field) -> String {
  match field.snake {
    "stack_index" => "stack"
    "location_indices" => "locations"
    "mapping_index" => "mapping"
    "function_index" => "function"
    "link_index" => "link"
    "attribute_indices" => "attributes"
    "key_strindex" => "key"
    "string_value_strindex" => "string_value"
    "type_strindex" => "type"
    "unit_strindex" => "unit"
    "name_strindex" => "name"
    "system_name_strindex" => "system_name"
    "filename_strindex" => "filename"
    _ => field.snake
  }
}

///|
fn sorted_values(items : Array[Json]) -> Array[Json] {
  let keyed = items.map(item => (item.stringify(), item))
  keyed.sort_by((a, b) => a.0.compare(b.0))
  keyed.map(entry => entry.1)
}

///|
fn resolve_value(
  semantic : Array[Array[Json]],
  table : Int32,
  n : Int32,
) -> Json {
  if n == 0 {
    if table == 0 {
      Json::string("")
    } else {
      Json::null()
    }
  } else {
    semantic[table][n]
  }
}

///|
// Semantic expansion follows source dictionary references. It takes no merge maps
// or output dictionary and does not use the merge traversal.
fn expand_message(
  value : Json,
  kind : MessageKind,
  semantic : Array[Array[Json]],
  exclude~ : String = "",
) -> Json {
  let obj = object(value)
  let expanded : Map[String, Json] = Map([])
  for field in fields(kind) {
    if field.snake == exclude {
      continue
    }
    let present = obj.get(field.camel)
    let item = present.unwrap_or(Json::null())
    let name = semantic_field(field)
    if reference_table(field) is Some(table) {
      if field.repeated {
        let refs = array(item).map(n => {
          resolve_value(semantic, table, json_index(n))
        })
        if !refs.is_empty() {
          expanded[name] = Json::array(
            if field.snake == "attribute_indices" {
              sorted_values(refs)
            } else {
              refs
            },
          )
        }
      } else if kind == KeyValue {
        if json_index(item) != 0 {
          expanded[name] = resolve_value(semantic, table, json_index(item))
        }
      } else if kind != AnyValue || !(item is Null) {
        let resolved = resolve_value(semantic, table, json_index(item))
        if !(resolved is Null) && !(resolved is String("") && kind != AnyValue) {
          expanded[name] = resolved
        }
      }
    } else if field.shape is Message(nested) {
      if field.repeated {
        let records = array(item).map(record => {
          expand_message(record, nested, semantic)
        })
        let ordered = field.snake != "attributes" && kind != KeyValueList
        if !records.is_empty() {
          expanded[name] = Json::array(
            if ordered {
              records
            } else {
              sorted_values(records)
            },
          )
        }
      } else {
        let record = expand_message(item, nested, semantic)
        if kind == AnyValue || record != Json::empty_object() {
          expanded[name] = record
        }
      }
    } else if !(item is Null) {
      expanded[name] = item
    }
  }
  // Inline and referenced keys must get the same position in the canonical object.
  let keys = expanded.keys().collect()
  keys.sort()
  let result : Map[String, Json] = Map([])
  for key in keys {
    result[key] = expanded[key]
  }
  Json::object(result)
}

///|
fn expand_dictionary(dict : Array[Array[Json]]) -> Array[Array[Json]] {
  let semantic : Array[Array[Json]] = []
  for t, table in tables {
    let expanded : Array[Json] = []
    for i, item in dict[t] {
      let value = match table.kind {
        Some(kind) if i > 0 => expand_message(item, kind, semantic)
        _ if i == 0 => sentinel(table)
        _ => item
      }
      expanded.push(value)
    }
    semantic.push(expanded)
  }
  semantic
}

///|
fn dictionary_pool() -> Array[Map[String, Int32]] {
  tables.iter().map(_ => Map([])).collect()
}

///|
// An entry is identified by its exact canonical fields and already interned
// dependencies. Strings stay inline because OTLP also uses inline string values.
fn dictionary_projection(
  dict : Array[Array[Json]],
  pool : Array[Map[String, Int32]],
) -> Array[Array[Json]] {
  let semantic : Array[Array[Json]] = []
  for t, table in tables {
    let projected : Array[Json] = []
    for i, item in dict[t] {
      let token = match table.kind {
        Some(kind) => {
          let value = if i == 0 {
            sentinel(table)
          } else {
            expand_message(item, kind, semantic)
          }
          let key = value.stringify()
          let id = match pool[t].get(key) {
            Some(id) => id
            None => {
              let id = pool[t].length()
              pool[t][key] = id
              id
            }
          }
          Json(id)
        }
        _ if i == 0 => sentinel(table)
        _ => item
      }
      projected.push(token)
    }
    semantic.push(projected)
  }
  semantic
}
