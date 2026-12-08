///|
priv struct Table {
  snake : String
  camel : String
  kind : MessageKind?
}

///|
// Dictionary dependencies precede their consumers.
let tables : ReadOnlyArray[Table] = [
  { snake: "string_table", camel: "stringTable", kind: None, },
  {
    snake: "attribute_table",
    camel: "attributeTable",
    kind: Some(KeyValueAndUnit),
  },
  { snake: "mapping_table", camel: "mappingTable", kind: Some(Mapping), },
  { snake: "function_table", camel: "functionTable", kind: Some(Function), },
  { snake: "link_table", camel: "linkTable", kind: Some(Link), },
  { snake: "location_table", camel: "locationTable", kind: Some(Location), },
  { snake: "stack_table", camel: "stackTable", kind: Some(Stack), },
]

///|
fn reference_table(field : Field) -> Int32? {
  match field.snake {
    "attribute_indices" => Some(1)
    "mapping_index" => Some(2)
    "function_index" => Some(3)
    "link_index" => Some(4)
    "location_indices" => Some(5)
    "stack_index" => Some(6)
    name if name.has_suffix("_strindex") => Some(0)
    _ => None
  }
}

///|
fn requires_reference(kind : MessageKind, field : Field) -> Bool {
  match field.snake {
    "attribute_indices"
    | "location_indices"
    | "function_index"
    | "stack_index" => true
    "key_strindex" => kind == KeyValueAndUnit
    _ => false
  }
}

///|
fn dictionary(request : Export) -> Array[Array[Json]] {
  let dict = object(request.root.get("dictionary").unwrap_or(Json::null()))
  tables.iter().map(table => entries(dict, table.camel)).collect()
}

///|
fn json_index(value : Json) -> Int32 {
  guard value is Number(n, ..) else { return 0 }
  n.to_int()
}

///|
fn sentinel(table : Table) -> Json {
  if table.kind is None {
    Json::string("")
  } else {
    Json::empty_object()
  }
}

///|
fn is_zero_id(text : String, size : Int32) -> Bool {
  text == "" || text == @base64.encode(Bytes::make(size, b'\x00')[:])
}

///|
fn is_sentinel(table : Table, item : Json) -> Bool {
  if table.kind == Some(Link) {
    let obj = object(item)
    is_zero_id(string_value(obj, "traceId"), 16) &&
    is_zero_id(string_value(obj, "spanId"), 8)
  } else {
    item == sentinel(table)
  }
}

///|
// Walk a typed message without including the request's dictionary. Dictionary records
// are visited with their own type and owner by the caller.
fn walk_refs(
  json : Json,
  kind : MessageKind,
  path : String,
  on_message : (Json, MessageKind, String) -> Unit,
  on_ref : (Int32, Int32, Bool, String) -> Unit,
) -> Unit {
  on_message(json, kind, path)
  let obj = object(json)
  for field in fields(kind) {
    if kind == ExportProfilesServiceRequest && field.snake == "dictionary" {
      continue
    }
    let location = child(path, field.snake)
    let value = obj.get(field.camel).unwrap_or(Json::null())
    if reference_table(field) is Some(table) {
      let required = requires_reference(kind, field)
      if field.repeated {
        for i, item in array(value) {
          on_ref(table, json_index(item), required, "\{location}[\{i}]")
        }
      } else {
        on_ref(table, json_index(value), required, location)
      }
    } else if field.shape is Message(nested) {
      if field.repeated {
        for i, item in array(value) {
          walk_refs(item, nested, "\{location}[\{i}]", on_message, on_ref)
        }
      } else if !(value is Null) {
        walk_refs(value, nested, location, on_message, on_ref)
      }
    }
  }
}

///|
fn dictionary_key(dict : Array[Array[Json]], n : Int32) -> String? {
  guard n >= 0 && n < dict[0].length() && dict[0][n] is String(value) else {
    return None
  }
  Some(value)
}

///|
fn attribute_key(
  value : Json,
  kind : MessageKind,
  dict : Array[Array[Json]],
) -> String? {
  let obj = object(value)
  let n = index(obj, "keyStrindex")
  if n != 0 || kind == KeyValueAndUnit {
    dictionary_key(dict, n)
  } else {
    Some(string_value(obj, "key"))
  }
}

///|
fn export_with_dictionary(
  resources : Array[Json],
  dict : Array[Array[Json]],
) -> Export {
  let merged : Map[String, Json] = Map([])
  for field in fields(ProfilesDictionary) {
    if tables.search_by(table => table.camel == field.camel) is Some(t) {
      merged[field.camel] = Json::array(dict[t])
    }
  }
  {
    root: {
      "resourceProfiles": Json::array(resources),
      "dictionary": Json::object(merged),
    },
  }
}
