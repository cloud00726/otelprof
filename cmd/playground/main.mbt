///|
extern "js" fn install(
  f : (String, String, String, String, Bool) -> String,
) -> Unit =
  #| (f) => { globalThis.otelprofRun = f; }

///|
fn source(data : String) -> @profiles.Export raise {
  if data.has_prefix("json:") {
    @profiles.decode(@base64.decode(data[5:]), ProtoJson)
  } else {
    @profiles.decode(@base64.decode(data[:]), Protobuf)
  }
}

///|
fn execute(
  mode : String,
  data : String,
  a : String,
  b : String,
  json : Bool,
) -> Json raise {
  let format : @profiles.Format = if json { ProtoJson } else { Protobuf }
  let bytes = @base64.decode(data[:])
  let input = @profiles.decode(bytes, format)
  let validation = @profiles.validate(input)
  if !validation.valid {
    return { "validation": ToJson::to_json(validation) }
  }
  let stats = @profiles.statistics(input)
  let result : Map[String, Json] = {
    "validation": ToJson::to_json(validation),
    "statistics": ToJson::to_json(stats),
  }
  match mode {
    "document" => {
      let wire = @profiles.encode(input, ProtoJson)
      result["document"] = @json.parse(@utf8.decode(wire[:]))
    }
    "diff" => {
      let before = source(a)
      result["diff"] = ToJson::to_json(
        @profiles.diff(before, input, summary=true),
      )
    }
    "verify" => {
      let first = source(a)
      let second = source(b)
      result["verification"] = ToJson::to_json(
        @profiles.verify_merge([first, second], input),
      )
    }
    "inspect" =>
      if stats.samples > 0 {
        let path : @profiles.SamplePath = {
          resource: 0,
          scope: 0,
          profile: 0,
          sample: 0,
        }
        let view = @profiles.inspect(input, sample=path) catch {
          _ => return Json::object(result)
        }
        result["sample"] = ToJson::to_json(view.sample)
      }
    "compact" => {
      let compacted = @profiles.compact(input)
      guard compacted.request is Some(output) else {
        return { "validation": ToJson::to_json(compacted.validation) }
      }
      let wire = @profiles.encode(output, format)
      let check = @profiles.verify_merge(
        [input],
        @profiles.decode(wire, format),
      )
      result["verification"] = ToJson::to_json(check)
      result["removed"] = ToJson::to_json(compacted.removed)
      result["before"] = ToJson::to_json(
        @profiles.encode(input, format).length(),
      )
      result["after"] = ToJson::to_json(wire.length())
      if check.valid {
        result["download"] = ToJson::to_json(@base64.encode(wire[:]))
      }
    }
    _ => return { "error": "Unknown operation" }
  }
  Json::object(result)
}

///|
fn main {
  install(fn(mode, data, a, b, json) {
    let value = execute(mode, data, a, b, json) catch {
      e => { "error": e.to_string() }
    }
    value.stringify()
  })
}
