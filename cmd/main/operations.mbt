///|
priv struct InputBudget {
  mut bytes : Int64
  mut samples : Int64
}

///|
async fn load_input(
  options : Options,
  path : String,
  format : @profiles.Format?,
  label : String,
  budget : InputBudget,
) -> (@profiles.Export, @profiles.Statistics, (Bytes, @profiles.Format)?) {
  let limit_totals = options.operation == "fingerprint" ||
    options.operation == "merge" ||
    options.operation == "verify" ||
    options.operation == "diff"
  let remaining = if limit_totals {
    options.max_total_input_bytes - budget.bytes
  } else {
    0x7fffffffffffffffL
  }
  let bytes = if path == "-" {
    read_stdin(options.limits, label, remaining~)
  } else {
    read_bytes(path, options.limits, label, remaining~)
  }
  budget.bytes += bytes.length().to_int64()
  let detected_format = input_format(path, bytes, format)
  let request = @profiles.decode(
    bytes,
    detected_format,
    limits=options.limits,
    path=label,
  )
  let stats = @profiles.statistics(request)
  budget.samples += stats.samples.to_int64()
  if limit_totals && budget.samples > options.max_samples {
    raise @profiles.Structural(
      make_diagnostic(
        "sample_limit",
        label,
        "total samples exceed the budget of \{options.max_samples}",
      ),
    )
  }
  let original = if options.operation == "compact" {
    Some((bytes, detected_format))
  } else {
    None
  }
  (request, stats, original)
}

///|
async fn execute(options : Options, report : Report) -> Unit {
  let inputs : Array[@profiles.Export] = []
  let input_stats : Array[Json] = []
  let budget : InputBudget = { bytes: 0L, samples: 0L, }
  let mut compact_source : (Bytes, @profiles.Format)? = None
  report.statistics["inputs"] = Json::array(input_stats)
  for i, path in options.inputs {
    let label = if options.operation == "diff" {
      if i == 0 {
        "before"
      } else {
        "after"
      }
    } else {
      "input[\{i}]"
    }
    let explicit = if options.operation == "diff" && i == 1 {
      options.candidate_format
    } else {
      options.format
    }
    let (request, stats, original) = load_input(
      options, path, explicit, label, budget,
    ) catch {
      @profiles.Structural({ code: "total_input_limit" | "sample_limit", .. }) as error => {
        report.error(error)
        return
      }
      error => {
        report.error(error)
        continue
      }
    }
    compact_source = original
    if options.operation != "validate" {
      inputs.push(request)
    }
    input_stats.push(
      Json::object({
        "index": Json(i),
        "file": Json(path),
        "counts": Json(stats),
      }),
    )
    if options.operation == "validate" {
      report.validation(
        @profiles.validate(request, limits=options.limits, path="input[\{i}]"),
      )
    }
  }
  if report.status != 0 {
    return
  }
  match options.operation {
    "inspect" => {
      let inspection = @profiles.inspect(
        inputs[0],
        sample?=options.sample,
        limits=options.limits,
      )
      report.validation(inspection.validation)
      if inspection.sample is Some(sample) {
        report.statistics["sample"] = sample
      }
    }
    "verify" => {
      report.verification_stage = "failed"
      let path = options.candidate.unwrap()
      let (request, stats, _) = load_input(
        options,
        path,
        options.candidate_format,
        "candidate",
        budget,
      )
      report.statistics["candidate"] = Json(stats)
      report.statistics["strict_grouping"] = Json(options.strict)
      let verdict = @profiles.verify_merge(
        inputs,
        request,
        strict_grouping=options.strict,
        limits=options.limits,
        max_diagnostic_bytes=options.max_diagnostic_bytes,
      )
      report.validation(verdict)
      if verdict.valid {
        report.verification_stage = "passed"
      }
    }
    "diff" => {
      report.verification_stage = "failed"
      let result = @profiles.diff(
        inputs[0],
        inputs[1],
        strict_grouping=options.strict,
        limits=options.limits,
        max_diagnostic_bytes=options.max_diagnostic_bytes,
        summary=options.summary,
        top=options.top,
      )
      report.validation({
        valid: result.equal,
        diagnostics: result.diagnostics,
        omitted_diagnostics: result.omitted_diagnostics,
      })
      report.statistics["complete"] = Json(result.complete)
      if result.complete {
        report.statistics["equal"] = Json(result.equal)
        report.statistics["added"] = Json(result.added)
        report.statistics["removed"] = Json(result.removed)
        report.statistics["changed"] = Json(result.changed)
      }
      if result.summary is Some(summary) {
        report.statistics["summary"] = Json(summary)
      }
      if result.equal {
        report.verification_stage = "passed"
      }
    }
    "merge" => {
      let merged = @profiles.merge(
        inputs,
        limits=options.limits,
        max_diagnostic_bytes=options.max_diagnostic_bytes,
      )
      report.validation(merged.validation)
      report.statistics["batches"] = Json(merged.batches)
      guard merged.request is Some(request) else { return }
      let before : Map[String, Int64] = Map([])
      let mut samples_before = 0L
      for batch in merged.batches {
        for name, count in batch.statistics.dictionary {
          before[name] = before.get(name).unwrap_or(0L) + count.to_int64()
        }
        samples_before += batch.statistics.samples.to_int64()
      }
      report.statistics["before"] = Json::object({
        "dictionary": Json(before),
        "samples": Json(samples_before),
      })
      commit_profiles(options, report, request, inputs, verify=options.verify)
    }
    "compact" => {
      let compacted = @profiles.compact(
        inputs[0],
        limits=options.limits,
        max_diagnostic_bytes=options.max_diagnostic_bytes,
      )
      report.validation(compacted.validation)
      report.statistics["dictionary_removed"] = Json(compacted.removed)
      guard compacted.request is Some(request) else { return }
      let passthrough = if compacted.removed.values().all(count => count == 0) {
        compact_source
      } else {
        None
      }
      commit_profiles(
        options,
        report,
        request,
        inputs,
        verify=true,
        input_bytes=budget.bytes,
        passthrough?,
      )
    }
    "fingerprint" => {
      let request = inputs[0]
      let stats = @profiles.statistics(request)
      let (value, validation) = @profiles.fingerprint_checked(
        request,
        relaxed=!options.strict,
        limits=options.limits,
        max_diagnostic_bytes=options.max_diagnostic_bytes,
      )
      report.validation(validation)
      guard value is Some(digest) else { return }
      report.statistics["algorithm"] = Json("SHA-256")
      report.statistics["version"] = Json(1)
      report.statistics["grouping"] = Json(
        if options.strict {
          "strict"
        } else {
          "relaxed"
        },
      )
      report.statistics["resources"] = Json(stats.resources)
      report.statistics["profiles"] = Json(stats.profiles)
      report.statistics["samples"] = Json(stats.samples)
      report.statistics["digest"] = Json(digest)
    }
    _ => ()
  }
}

///|
async fn commit_profiles(
  options : Options,
  report : Report,
  request : @profiles.Export,
  inputs : Array[@profiles.Export],
  verify~ : Bool,
  input_bytes? : Int64,
  passthrough? : (Bytes, @profiles.Format),
) -> Unit {
  let output = options.output.unwrap()
  let format = options.output_format.unwrap_or(
    if output.has_suffix(".json") {
      ProtoJson
    } else {
      Protobuf
    },
  )
  report.output_stage = "failed"
  let bytes = match passthrough {
    Some((bytes, input_format)) if input_format == format => bytes
    _ => @profiles.encode(request, format)
  }
  report.statistics["output"] = Json(@profiles.statistics(request))
  report.statistics["output_bytes"] = Json(bytes.length())
  report.statistics["output_committed"] = Json(false)
  report.statistics["verified"] = Json(false)
  if input_bytes is Some(input_size) {
    report.statistics["input_bytes"] = Json(input_size)
    report.statistics["saved_bytes"] = Json(
      input_size - bytes.length().to_int64(),
    )
  }
  let label = if verify { "candidate" } else { "output" }
  if bytes.length() > options.limits.max_input_bytes {
    raise @profiles.Structural(
      make_diagnostic(
        "input_limit",
        label,
        "output exceeds \{options.limits.max_input_bytes} bytes",
      ),
    )
  }
  if !verify {
    ignore(@profiles.decode(bytes, format, limits=options.limits, path=label))
  }
  let committed = write_atomic(output, bytes, async fn(temp) {
    if !verify {
      return true
    }
    report.verification_stage = "failed"
    let written = read_request(temp, Some(format), options.limits, "candidate")
    let verdict = @profiles.verify_merge(
      inputs,
      written,
      limits=options.limits,
      max_diagnostic_bytes=options.max_diagnostic_bytes,
    )
    report.validation(verdict)
    if verdict.valid {
      report.verification_stage = "passed"
    }
    verdict.valid
  })
  if committed {
    report.output_stage = "committed"
  }
  report.statistics["output_committed"] = Json(committed)
  report.statistics["verified"] = Json(verify && committed)
}
