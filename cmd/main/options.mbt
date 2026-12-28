///|
let cli_version : String = "0.10.1"

///|
let usage : String =
  #|otelprof inspect INPUT [--sample RESOURCE/SCOPE/PROFILE/SAMPLE] [--json]
  #|otelprof validate INPUT...
  #|otelprof merge INPUT... --output FILE [--verify] [--output-format pb|json]
  #|otelprof compact INPUT --output FILE [--output-format pb|json]
  #|otelprof verify INPUT... --candidate FILE [--candidate-format pb|json] [--relaxed-groups]
  #|otelprof diff BEFORE AFTER [--candidate-format pb|json] [--relaxed-groups]
  #|              [--summary [--top N]]
  #|otelprof fingerprint INPUT [--relaxed-groups]
  #|
  #|Common: --format auto|pb|json    --report FILE    --json    -h, --help    -V, --version
  #|        --max-input-bytes N    --max-dictionary-entries N    --max-diagnostics N
  #|        --max-total-input-bytes N    --max-samples N    --max-diagnostic-bytes N
  #|Use -- before input paths starting with a hyphen.
  #|Use - once across all inputs, including --candidate, to read standard input.
  #|Exit status: 0 success, 1 invalid structure or semantics, 2 usage, I/O or incompatible format.

///|
priv suberror CliError {
  Usage(String)
  FileError(String, String)
}

///|
priv struct Options {
  operation : String
  inputs : Array[String]
  output : String?
  candidate : String?
  report : String?
  format : @profiles.Format?
  candidate_format : @profiles.Format?
  output_format : @profiles.Format?
  sample : @profiles.SamplePath?
  verify : Bool
  strict : Bool
  json : Bool
  summary : Bool
  top : Int32
  limits : @profiles.Limits
  max_total_input_bytes : Int64
  max_samples : Int64
  max_diagnostic_bytes : Int64
}

///|
fn positive(text : String, option : String) -> Int32 raise CliError {
  let count = @string.parse_int(text) catch {
    _ => raise Usage("\{option} requires a positive integer")
  }
  guard count > 0 else { raise Usage("\{option} requires a positive integer") }
  count
}

///|
fn parse_format(
  options : Map[String, String],
  name : String,
) -> @profiles.Format? raise CliError {
  match options.get(name) {
    None | Some("auto") => None
    Some("pb") => Some(Protobuf)
    Some("json") => Some(ProtoJson)
    Some(_) => raise Usage("\{name} expects auto, pb or json")
  }
}

///|
fn sample_path(text : String) -> @profiles.SamplePath raise CliError {
  let parts = text.split("/").collect()
  guard parts is [r, s, p, n] else {
    raise Usage("--sample requires RESOURCE/SCOPE/PROFILE/SAMPLE")
  }
  let indices = [r, s, p, n].map(part => {
    let index = @string.parse_int(part) catch {
      _ => raise Usage("--sample indices must be nonnegative integers")
    }
    guard index >= 0 else {
      raise Usage("--sample indices must be nonnegative integers")
    }
    index
  })
  {
    resource: indices[0],
    scope: indices[1],
    profile: indices[2],
    sample: indices[3],
  }
}

///|
fn limit(
  values : Map[String, String],
  name : String,
  fallback : Int32,
) -> Int32 raise CliError {
  match values.get(name) {
    Some(text) => positive(text, name)
    None => fallback
  }
}

///|
fn budget(
  values : Map[String, String],
  name : String,
  fallback : Int64,
) -> Int64 raise CliError {
  guard values.get(name) is Some(text) else { return fallback }
  let amount = @string.parse_int64(text) catch {
    _ => raise Usage("\{name} requires a positive integer")
  }
  guard amount > 0L else { raise Usage("\{name} requires a positive integer") }
  amount
}

///|
fn parse(args : Array[String]) -> Options raise CliError {
  guard args.length() > 1 else { raise Usage("expected a command") }
  let operation = args[1]
  guard [
    "inspect", "validate", "merge", "verify", "compact", "diff", "fingerprint",
  ].contains(operation) else {
    raise Usage("unknown command \{operation}")
  }
  let inputs : Array[String] = []
  let values : Map[String, String] = Map([])
  let mut positional = false
  let mut i = 2
  while i < args.length() {
    let arg = args[i]
    i += 1
    if positional || arg == "-" || !arg.has_prefix("-") {
      inputs.push(arg)
      continue
    }
    if arg == "--" {
      positional = true
      continue
    }
    guard !values.contains(arg) else { raise Usage("duplicate option \{arg}") }
    let takes_value = match arg {
      "--format"
      | "--report"
      | "--max-input-bytes"
      | "--max-dictionary-entries"
      | "--max-diagnostics"
      | "--max-total-input-bytes"
      | "--max-samples"
      | "--max-diagnostic-bytes" => true
      "--json" => false
      "--sample" if operation == "inspect" => true
      "--output" | "--output-format" if operation == "merge" ||
        operation == "compact" => true
      "--verify" if operation == "merge" => false
      "--candidate" if operation == "verify" => true
      "--candidate-format" if operation == "verify" || operation == "diff" =>
        true
      "--top" if operation == "diff" => true
      "--summary" if operation == "diff" => false
      "--relaxed-groups" if operation == "verify" ||
        operation == "diff" ||
        operation == "fingerprint" => false
      _ => raise Usage("unexpected option \{arg} for \{operation}")
    }
    if takes_value {
      guard i < args.length() && !args[i].has_prefix("--") else {
        raise Usage("missing value for \{arg}")
      }
      values[arg] = args[i]
      i += 1
    } else {
      values[arg] = ""
    }
  }
  guard !inputs.is_empty() else {
    raise Usage("at least one input file is required")
  }
  if operation == "diff" && inputs.length() != 2 {
    raise Usage("diff requires exactly two input files (BEFORE AFTER)")
  }
  if (
      operation == "inspect" ||
      operation == "compact" ||
      operation == "fingerprint"
    ) &&
    inputs.length() != 1 {
    raise Usage("\{operation} requires one input file")
  }
  if (operation == "merge" || operation == "compact") &&
    !values.contains("--output") {
    raise Usage("\{operation} requires --output FILE")
  }
  if operation == "verify" && !values.contains("--candidate") {
    raise Usage("verify requires --candidate FILE")
  }
  if values.contains("--top") && !values.contains("--summary") {
    raise Usage("--top requires --summary")
  }
  let stdin_count = inputs.filter(path => path == "-").length()
  if stdin_count > 1 ||
    (stdin_count == 1 && values.get("--candidate") == Some("-")) {
    raise Usage("at most one input may be '-' (standard input)")
  }
  let defaults = @profiles.Limits::default()
  let sample = match values.get("--sample") {
    Some(value) => Some(sample_path(value))
    None => None
  }
  {
    operation,
    inputs,
    sample,
    output: values.get("--output"),
    candidate: values.get("--candidate"),
    report: values.get("--report"),
    format: parse_format(values, "--format"),
    candidate_format: parse_format(values, "--candidate-format"),
    output_format: parse_format(values, "--output-format"),
    verify: values.contains("--verify"),
    strict: !values.contains("--relaxed-groups"),
    json: values.contains("--json"),
    summary: values.contains("--summary"),
    top: match values.get("--top") {
      Some(value) => positive(value, "--top")
      None => 10
    },
    max_total_input_bytes: budget(values, "--max-total-input-bytes", 268435456L),
    max_samples: budget(values, "--max-samples", 1000000L),
    max_diagnostic_bytes: budget(values, "--max-diagnostic-bytes", 1048576L),
    limits: {
      max_input_bytes: limit(
        values,
        "--max-input-bytes",
        defaults.max_input_bytes,
      ),
      max_dictionary_entries: limit(
        values,
        "--max-dictionary-entries",
        defaults.max_dictionary_entries,
      ),
      max_diagnostics: limit(
        values,
        "--max-diagnostics",
        defaults.max_diagnostics,
      ),
    },
  }
}

///|
fn json_requested(args : Array[String]) -> Bool {
  for i in 1..<args.length() {
    if args[i] == "--" {
      return false
    }
    if args[i] == "--json" {
      return true
    }
  }
  false
}

///|
fn has_flag(args : Array[String], long : String, short : String) -> Bool {
  for i in 1..<args.length() {
    let arg = args[i]
    if arg == "--" {
      return false
    }
    if arg == long || arg == short {
      return true
    }
  }
  false
}

///|
fn help_requested(args : Array[String]) -> Bool {
  if args.length() <= 1 {
    return false
  }
  let first = args[1]
  if first == "--help" || first == "-h" || first == "help" {
    return true
  }
  ["inspect", "validate", "merge", "verify", "compact", "diff"].contains(first) &&
  has_flag(args, "--help", "-h")
}

///|
fn version_requested(args : Array[String]) -> Bool {
  args.length() == 2 &&
  (args[1] == "--version" || args[1] == "-V" || args[1] == "version")
}
