///|
priv struct Report {
  operation : String
  inputs : Array[String]
  output : String?
  candidate : String?
  limit : Int32
  mut status : Int32
  mut omitted : Int32
  mut verification_stage : String
  mut output_stage : String
  mut report_stage : String
  diagnostics : Array[@profiles.Diagnostic]
  diagnostic_sizes : Array[Int64]
  max_diagnostic_bytes : Int64
  mut diagnostic_bytes : Int64
  statistics : Map[String, Json]
}

///|
fn Report::new(operation : String, options? : Options) -> Report {
  let verifies = operation == "verify" ||
    operation == "compact" ||
    (options is Some(parsed) && parsed.verify)
  let destination = options.bind(parsed => parsed.report)
  {
    operation,
    inputs: options.map(parsed => parsed.inputs).unwrap_or([]),
    output: options.bind(parsed => parsed.output),
    candidate: options.bind(parsed => parsed.candidate),
    limit: options
    .map(parsed => parsed.limits)
    .unwrap_or(@profiles.Limits::default()).max_diagnostics,
    status: 0,
    omitted: 0,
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
    diagnostics: [],
    diagnostic_sizes: [],
    max_diagnostic_bytes: options
    .map(parsed => parsed.max_diagnostic_bytes)
    .unwrap_or(1048576L),
    diagnostic_bytes: 0L,
    statistics: Map([]),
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
  let warning = if d.severity == "error" {
    self.diagnostics.search_by(item => item.severity == "warning")
  } else {
    None
  }
  if self.diagnostics.length() >= self.limit && warning is None {
    self.omitted += 1
    return
  }
  let size = @utf8.encode(Json(d).stringify()).length().to_int64()
  if warning is Some(i) &&
    (
      self.diagnostics.length() >= self.limit ||
      size > self.max_diagnostic_bytes - self.diagnostic_bytes
    ) &&
    size <=
    self.max_diagnostic_bytes - self.diagnostic_bytes + self.diagnostic_sizes[i] {
    let _ = self.diagnostics.remove(i)
    self.diagnostic_bytes -= self.diagnostic_sizes.remove(i)
    self.omitted += 1
  }
  if self.diagnostics.length() < self.limit &&
    size <= self.max_diagnostic_bytes - self.diagnostic_bytes {
    self.diagnostics.push(d)
    self.diagnostic_sizes.push(size)
    self.diagnostic_bytes += size
  } else {
    self.omitted += 1
  }
}

///|
fn Report::validation(self : Report, value : @profiles.Validation) -> Unit {
  for d in value.diagnostics {
    self.add(d)
  }
  self.omitted += value.omitted_diagnostics
  if !value.valid {
    self.status = self.status.max(1)
  }
}

///|
fn Report::json(self : Report) -> Json {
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
    "diagnostics": Json(self.diagnostics),
    "omitted_diagnostics": Json(self.omitted),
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
  for d in report.diagnostics {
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
  if report.omitted > 0 {
    @stdio.stderr.write("\{report.omitted} additional diagnostics omitted\n")
  }
}
