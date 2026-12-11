///|
fn check_keys(
  findings : Findings,
  items : Array[Json],
  path : String,
  key : (Json) -> String?,
) -> Unit {
  let seen : Map[String, Int32] = Map([])
  for i, item in items {
    if key(item) is Some(name) {
      if seen.get(name) is Some(previous) {
        findings.error(
          "duplicate_attribute_key",
          "\{path}[\{i}]",
          "attribute key \{Json::string(name).stringify()} also occurs at index \{previous}",
        )
      } else {
        seen[name] = i
      }
    }
  }
}

///|
fn check_id(
  findings : Findings,
  obj : Map[String, Json],
  name : String,
  path : String,
  length : Int32,
  required : Bool,
) -> Unit {
  let text = string_value(obj, name)
  if text == "" && !required {
    return
  }
  let size = (@base64.decode(text) catch { _ => b"" }).length()
  if size != length || is_zero_id(text, length) {
    findings.error(
      "invalid_id",
      path,
      "expected a nonzero \{length}-byte identifier",
    )
  }
}

///|
fn check_message(
  findings : Findings,
  dict : Array[Array[Json]],
  json : Json,
  kind : MessageKind,
  path : String,
) -> Unit {
  let obj = object(json)
  for field in fields(kind) {
    let location = child(path, field.snake)
    match field.snake {
      "attribute_indices" =>
        check_keys(findings, entries(obj, field.camel), location, item => {
          let n = json_index(item)
          if n > 0 && n < dict[1].length() {
            attribute_key(dict[1][n], KeyValueAndUnit, dict)
          } else {
            None
          }
        })
      "attributes" =>
        check_keys(findings, entries(obj, field.camel), location, item => {
          attribute_key(item, KeyValue, dict)
        })
      "values" if kind == KeyValueList =>
        check_keys(findings, entries(obj, field.camel), location, item => {
          attribute_key(item, KeyValue, dict)
        })
      _ => ()
    }
  }
  match kind {
    Resource => {
      let names : Map[String, Bool] = Map([])
      for attribute in entries(obj, "attributes") {
        if attribute_key(attribute, KeyValue, dict) is Some(name) {
          names[name] = true
        }
      }
      for i, entity in entries(obj, "entityRefs") {
        let entity_path = "\{path}.entity_refs[\{i}]"
        let reference = object(entity)
        if string_value(reference, "type") == "" {
          findings.error(
            "entity_type_required",
            child(entity_path, "type"),
            "entity type must be nonempty",
          )
        }
        if entries(reference, "idKeys").is_empty() {
          findings.error(
            "entity_identity_required",
            child(entity_path, "id_keys"),
            "entity requires at least one identifying attribute",
          )
        }
        for
          (camel, snake) in [
            ("idKeys", "id_keys"),
            ("descriptionKeys", "description_keys"),
          ] {
          for j, item in entries(reference, camel) {
            if item is String(key) && !names.contains(key) {
              findings.error(
                "unknown_entity_key",
                "\{entity_path}.\{snake}[\{j}]",
                "entity references an absent resource attribute",
              )
            }
          }
        }
      }
    }
    KeyValue => {
      if string_value(obj, "key") != "" && index(obj, "keyStrindex") != 0 {
        findings.error(
          "key_reference_conflict", path, "key and key_strindex cannot both be set",
        )
      }
      if attribute_key(json, kind, dict) == Some("") {
        findings.error(
          "empty_attribute_key", path, "attribute key must be nonempty",
        )
      }
    }
    KeyValueAndUnit =>
      if attribute_key(json, kind, dict) == Some("") {
        findings.error(
          "empty_attribute_key", path, "attribute key must be nonempty",
        )
      }
    Profile => {
      if (string_value(obj, "originalPayloadFormat") == "") !=
        (string_value(obj, "originalPayload") == "") {
        findings.error(
          "payload_pair_conflict", path, "original_payload and original_payload_format must be set together",
        )
      }
      check_id(findings, obj, "profileId", child(path, "profile_id"), 16, false)
    }
    Link => {
      check_id(findings, obj, "traceId", child(path, "trace_id"), 16, true)
      check_id(findings, obj, "spanId", child(path, "span_id"), 8, true)
    }
    Sample => {
      let values = entries(obj, "values").length()
      let timestamps = entries(obj, "timestampsUnixNano").length()
      if values == 0 && timestamps == 0 {
        findings.error(
          "empty_sample", path, "sample requires at least one value or timestamp",
        )
      }
      if values > 0 && timestamps > 0 && values != timestamps {
        findings.error(
          "sample_length_conflict", path, "values and timestamps must have equal lengths when both are present",
        )
      }
    }
    _ => ()
  }
}

///|
fn check_request(
  request : Export,
  limits : Limits,
  path : String,
  findings : Findings,
  pool~ : Array[Map[String, Int32]] = dictionary_pool(),
) -> Array[Array[Json]] {
  let dict = dictionary(request)
  let total = dict.fold(init=0L, (sum, table) => sum + table.length().to_int64())
  if total > limits.max_dictionary_entries.to_int64() {
    findings.error(
      "dictionary_limit",
      child(path, "dictionary"),
      "dictionary has \{total} entries; limit is \{limits.max_dictionary_entries}",
    )
    return []
  }
  let root = Json::object(request.root)
  let has_resources = !entries(request.root, "resourceProfiles").is_empty()
  let has_dictionary = total > 0 || request.root.contains("dictionary")
  if !has_resources && !has_dictionary {
    return dictionary_projection(dict, pool)
  }
  let reachable = dict.map(items => Array::make(items.length(), false))
  let roots : Array[(Int32, Int32)] = []
  let edges : Array[Array[Array[(Int32, Int32)]]] = dict.map(items => {
    items.map(_ => [])
  })
  let check_message = (value, kind, location) => {
    check_message(findings, dict, value, kind, location)
  }
  let visit = (value, kind, location, refs : Array[(Int32, Int32)]) => {
    walk_refs(value, kind, location, check_message, (
      table,
      n,
      required,
      ref_path,
    ) => {
      if n < 0 || n >= dict[table].length() {
        findings.error(
          "index_out_of_range",
          ref_path,
          "\{tables[table].snake} index \{n} outside [0, \{dict[table].length()})",
        )
      } else if n == 0 && required {
        findings.error(
          "required_reference", ref_path, "index zero is reserved for an unset reference",
        )
      } else if n != 0 {
        refs.push((table, n))
      }
    })
  }
  for t, table in tables {
    let items = dict[t]
    let location = child(child(path, "dictionary"), table.snake)
    if items.is_empty() || !is_sentinel(table, items[0]) {
      findings.error(
        "invalid_sentinel",
        location + "[0]",
        "required table zero element is missing or nonzero",
      )
    }
    if table.kind is Some(kind) {
      for i = 1; i < items.length(); i = i + 1 {
        visit(items[i], kind, "\{location}[\{i}]", edges[t][i])
      }
    }
  }
  visit(root, ExportProfilesServiceRequest, path, roots)
  while roots.pop() is Some((table, n)) {
    if !reachable[table][n] {
      reachable[table][n] = true
      roots.push_iter(edges[table][n].iter())
    }
  }
  let can_expand = findings.valid
  let semantic = if can_expand { dictionary_projection(dict, pool) } else { [] }
  for t, table in tables {
    let seen : Map[String, Int32] = Map([])
    let items = dict[t]
    let location = child(child(path, "dictionary"), table.snake)
    for i = 0; i < items.length(); i = i + 1 {
      if can_expand {
        let key = semantic[t][i].stringify()
        if seen.get(key) is Some(previous) {
          findings.warning(
            "duplicate_dictionary_item",
            "\{location}[\{i}]",
            "semantically equal to index \{previous}",
          )
        } else {
          seen[key] = i
        }
      }
      if i > 0 && !reachable[t][i] {
        findings.warning(
          "orphan_dictionary_item",
          "\{location}[\{i}]",
          "unreachable from the export records",
        )
      }
    }
  }
  semantic
}

///|
/// Validate references, dictionary invariants and structurally related field values.
pub fn validate(
  request : Export,
  limits~ : Limits = Limits::default(),
  path~ : String = "input[0]",
) -> Validation {
  let findings = Findings::new(limits~)
  ignore(check_request(request, limits, path, findings))
  findings.result()
}
