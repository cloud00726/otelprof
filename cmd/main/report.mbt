///|
priv struct Report {
  operation : String
  inputs : Array[String]
  output : String?
  candidate : String?
  mut status : Int32
  mut verification_stage : String
  mut output_stage : String
  mut report_stage : String
  findings : @profiles.Findings
  statistics : Map[String, Json]
}

///|
fn Report::new(operation : String, options? : Options) -> Report {
  let verifies = operation == "verify" ||
    operation == "compact" ||
    operation == "diff" ||
    (options is Some(parsed) && parsed.verify)
  let destination = options.bind(parsed => parsed.report)
  let limits = options
    .map(parsed => parsed.limits)
    .unwrap_or(@profiles.Limits::default())
  let max_diagnostic_bytes = options
    .map(parsed => parsed.max_diagnostic_bytes)
    .unwrap_or(1048576L)
  let statistics : Map[String, Json] = if operation == "diff" {
    {
      "complete": Json(false),
      "grouping": Json(
        if options.map(parsed => parsed.strict).unwrap_or(true) {
          "strict"
        } else {
          "relaxed"
        },
      ),
    }
  } else {
    Map([])
  }
  {
    operation,
    inputs: options.map(parsed => parsed.inputs).unwrap_or([]),
    output: options.bind(parsed => parsed.output),
    candidate: options.bind(parsed => parsed.candidate),
    status: 0,
    verification_stage: if verifies {
      "skipped"
    } else {
      "not_requested"
    },
    output_stage: if operation == "merge" || operation == "compact" {
      "skipped"
    } else {
      "not_requested"
    },
    report_stage: if destination is Some(_) {
      "skipped"
    } else {
      "not_requested"
    },
    findings: @profiles.Findings::new(limits~, max_diagnostic_bytes~),
    statistics,
  }
}

///|
fn make_diagnostic(
  code : String,
  path : String,
  message : String,
) -> @profiles.Diagnostic {
  {
    severity: "error",
    code,
    path,
    message,
    source: None,
    candidate: None,
    expected: None,
    actual: None,
  }
}

///|
fn Report::add(self : Report, d : @profiles.Diagnostic) -> Unit {
  self.findings.add(d)
}

///|
fn Report::validation(self : Report, value : @profiles.Validation) -> Unit {
  self.findings.merge(value)
  if !value.valid {
    self.status = self.status.max(1)
  }
}

///|
fn Report::json(self : Report) -> Json {
  let validation = self.findings.result()
  Json::object({
    "report_version": Json(1),
    "protocol_baseline": Json(@profiles.protocol_baseline),
    "operation": Json(self.operation),
    "status": Json(
      if self.status == 0 {
        "ok"
      } else if self.status == 1 {
        "invalid"
      } else {
        "error"
      },
    ),
    "exit_code": Json(self.status),
    "inputs": Json(self.inputs),
    "output": Json(self.output),
    "candidate": Json(self.candidate),
    "statistics": Json::object(self.statistics),
    "diagnostics": Json(validation.diagnostics),
    "omitted_diagnostics": Json(validation.omitted_diagnostics),
    "stages": Json::object({
      "verification": Json(self.verification_stage),
      "output": Json(self.output_stage),
      "report": Json(self.report_stage),
    }),
  })
}

///|
fn Report::error(self : Report, error : Error) -> Unit {
  match error {
    @profiles.Structural(d) => {
      self.status = self.status.max(1)
      self.add(d)
    }
    @profiles.FormatError(d) => {
      self.status = 2
      self.add(d)
    }
    Usage(message) => {
      self.status = 2
      self.add(make_diagnostic("usage", "arguments", message))
    }
    FileError(path, message) => {
      self.status = 2
      self.add(make_diagnostic("file_io", path, message))
    }
    _ => {
      self.status = 2
      self.add(make_diagnostic("unexpected_error", self.operation, "\{error}"))
    }
  }
}

///|
fn Report::render(self : Report) -> String {
  self.json().stringify(indent=2) + "\n"
}

///|
async fn Report::save(self : Report, path : String) -> Unit {
  // Render the success state into the file that will become visible on rename.
  self.report_stage = "written"
  try {
    let _ = write_atomic(path, @utf8.encode(self.render()), _ => true)
  } catch {
    error => {
      self.report_stage = "failed"
      self.error(error)
    }
  }
}

///|
async fn print_diagnostics(report : Report) -> Unit {
  let validation = report.findings.result()
  for d in validation.diagnostics {
    @stdio.stderr.write("\{d.severity} \{d.code} \{d.path}: \{d.message}\n")
    if d.source is Some(source) && source != d.path {
      @stdio.stderr.write("  source \{source}\n")
    }
    if d.expected is Some(value) {
      @stdio.stderr.write("  expected \{value.stringify()}\n")
    }
    if d.actual is Some(value) {
      @stdio.stderr.write("  actual   \{value.stringify()}\n")
    }
  }
  if validation.omitted_diagnostics > 0 {
    @stdio.stderr.write(
      "\{validation.omitted_diagnostics} additional diagnostics omitted\n",
    )
  }
}

///|
fn int_of(stats : Map[String, Json], name : String) -> Int32 {
  guard stats.get(name) is Some(Number(n, ..)) else { return 0 }
  n.to_int()
}

///|
fn text_of(stats : Map[String, Json], name : String) -> String {
  match stats.get(name) {
    Some(String(text)) => text
    Some(Number(n, ..)) => n.to_int().to_string()
    Some(value) => value.stringify()
    None => ""
  }
}

///|
/// Fingerprint text output: the canonical metadata followed by the digest.
fn Report::fingerprint_summary(self : Report) -> String {
  "Algorithm: \{text_of(self.statistics, "algorithm")}\n" +
  "Fingerprint version: \{text_of(self.statistics, "version")}\n" +
  "Grouping: \{text_of(self.statistics, "grouping")}\n" +
  "Resources: \{text_of(self.statistics, "resources")}\n" +
  "Profiles: \{text_of(self.statistics, "profiles")}\n" +
  "Samples: \{text_of(self.statistics, "samples")}\n" +
  "Semantic fingerprint: \{text_of(self.statistics, "digest")}\n"
}

///|
/// Diff text output for terminals and CI logs: verdict and full counts first,
/// specific differences follow on stderr via print_diagnostics.
fn Report::diff_summary(self : Report) -> String {
  match self.statistics.get("complete") {
    Some(False) => "diff comparison incomplete\n"
    Some(True) => {
      if self.statistics.get("equal") is Some(True) {
        return "diff equal\n"
      }
      let omitted = self.findings.result().omitted_diagnostics
      let tail = if omitted > 0 {
        " (\{omitted} diagnostics omitted)"
      } else {
        ""
      }
      "diff not equal: added \{int_of(self.statistics, "added")}, removed \{int_of(self.statistics, "removed")}, changed \{int_of(self.statistics, "changed")}\{tail}\n"
    }
    _ => ""
  }
}

///|
/// Human-readable --summary listing for terminals: one line per top group with
/// its added/removed/changed occurrence counts.
fn Report::summary_text(self : Report) -> String {
  guard self.statistics.get("summary") is Some(Object(summary)) else {
    return ""
  }
  let top = text_of(summary, "top")
  let total = text_of(summary, "total_groups")
  let remaining = text_of(summary, "remaining_groups")
  let remaining_added = text_of(summary, "remaining_added")
  let remaining_removed = text_of(summary, "remaining_removed")
  let remaining_changed = text_of(summary, "remaining_changed")
  let complete = text_of(summary, "complete")
  let out = StringBuilder()
  out.write_string(
    "Summary (complete=\{complete}, top \{top} of \{total} group(s)",
  )
  if remaining != "" && remaining != "0" {
    out.write_string(
      ", \{remaining} more not shown: added \{remaining_added}, removed \{remaining_removed}, changed \{remaining_changed}",
    )
  }
  out.write_string("):\n")
  match summary.get("groups") {
    Some(Array(groups)) =>
      for group in groups {
        guard group is Object(g) else { continue }
        let level = text_of(g, "level")
        let added = text_of(g, "added")
        let removed = text_of(g, "removed")
        let changed = text_of(g, "changed")
        let label = ["service_name", "profile_id", "stack"]
          .map(name => {
            match g.get(name) {
              Some(String(text)) if text != "" => "\{name}=\{text}"
              _ => ""
            }
          })
          .filter(part => part != "")
          .join(" ")
        out.write_string(
          "  \{level} \{label} added=\{added} removed=\{removed} changed=\{changed}\n",
        )
      }
    _ => ()
  }
  out.to_string()
}
