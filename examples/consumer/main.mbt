///|
fn main {
  let bytes =
    #|{"dictionary":{"stringTable":["","worker","cpu","nanoseconds","unused"],"functionTable":[{},{"nameStrindex":1}],"locationTable":[{},{"lines":[{"functionIndex":1}]}],"stackTable":[{},{"locationIndices":[1]}],"attributeTable":[{}],"mappingTable":[{}],"linkTable":[{}]},"resourceProfiles":[{"scopeProfiles":[{"profiles":[{"sampleType":{"typeStrindex":2,"unitStrindex":3},"samples":[{"stackIndex":1,"values":["9007199254740993"]}]}]}]}]}
  let original = try! @profiles.decode(@utf8.encode(bytes), ProtoJson)
  let merged = @profiles.merge([original, original])
  let combined = merged.request.unwrap()
  let compacted = @profiles.compact(combined)
  guard compacted.removed["string_table"] == 1 else {
    abort("expected one dead string")
  }
  let binary = try! @profiles.encode(compacted.request.unwrap(), Protobuf)
  let actual = try! @profiles.decode(binary, Protobuf)
  let verified = @profiles.verify_merge([original, original], actual)
  guard verified.valid else { abort("merged output changed meaning") }
  let compared = @profiles.diff(combined, actual)
  guard compared.equal && compared.complete else {
    abort(
      "compact output differs: added \{compared.added}, removed \{compared.removed}, changed \{compared.changed}",
    )
  }
  let summarized = @profiles.diff(combined, actual, summary=true)
  guard summarized.summary is Some(summary) && summary.complete else {
    abort("summary missing or incomplete")
  }
  let report = try! @profiles.inspect(actual)
  println(
    "independent consumer verified \{report.statistics.samples} samples, \{summary.total_groups} summary group(s)",
  )
}
