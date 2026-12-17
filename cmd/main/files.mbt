///|
fn input_format(
  path : String,
  bytes : Bytes,
  explicit : @profiles.Format?,
) -> @profiles.Format {
  if explicit is Some(format) {
    return format
  }
  if path.has_suffix(".json") {
    return ProtoJson
  }
  if path.has_suffix(".pb") || path.has_suffix(".protobuf") {
    return Protobuf
  }
  let mut start = if bytes.length() >= 3 &&
    bytes[0] == 0xef &&
    bytes[1] == 0xbb &&
    bytes[2] == 0xbf {
    3
  } else {
    0
  }
  while start < bytes.length() {
    match bytes[start] {
      9 | 10 | 13 | 32 => start += 1
      123 => return ProtoJson
      _ => break
    }
  }
  Protobuf
}

///|
async fn read_bytes(
  path : String,
  limits : @profiles.Limits,
  label : String,
  remaining~ : Int64 = 0x7fffffffffffffffL,
) -> Bytes {
  let individual = limits.max_input_bytes.to_int64()
  let allowed = individual.min(remaining)
  let limit_error = () => {
    if remaining < individual {
      @profiles.Structural(
        make_diagnostic(
          "total_input_limit",
          label,
          "file exceeds the remaining total input budget of \{remaining} bytes",
        ),
      )
    } else {
      @profiles.Structural(
        make_diagnostic(
          "input_limit",
          label,
          "input exceeds \{limits.max_input_bytes} bytes",
        ),
      )
    }
  }
  try {
    guard @fs.kind(path) == Regular else {
      raise FileError(path, "expected a regular file")
    }
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    if file.size() > allowed {
      raise limit_error()
    }
    let buffer = @buffer.Buffer()
    while file.read_some(
            max_len=(allowed - buffer.length().to_int64()).min(65535L).to_int() +
              1,
          )
          is Some(chunk) {
      if chunk.length().to_int64() > allowed - buffer.length().to_int64() {
        raise limit_error()
      }
      buffer.write_bytesview(chunk[:])
    }
    buffer.to_bytes()
  } catch {
    FileError(p, message) => raise FileError(p, message)
    @profiles.Structural(d) => raise @profiles.Structural(d)
    error => raise FileError(path, "\{error}")
  }
}

///|
async fn read_stdin(
  limits : @profiles.Limits,
  label : String,
  remaining~ : Int64 = 0x7fffffffffffffffL,
) -> Bytes {
  let individual = limits.max_input_bytes.to_int64()
  let allowed = individual.min(remaining)
  let limit_error = () => {
    if remaining < individual {
      @profiles.Structural(
        make_diagnostic(
          "total_input_limit",
          label,
          "input exceeds the remaining total input budget of \{remaining} bytes",
        ),
      )
    } else {
      @profiles.Structural(
        make_diagnostic(
          "input_limit",
          label,
          "input exceeds \{limits.max_input_bytes} bytes",
        ),
      )
    }
  }
  try {
    let buffer = @buffer.Buffer()
    while @stdio.stdin.read_some(max_len=65536) is Some(chunk) {
      if chunk.length().to_int64() > allowed - buffer.length().to_int64() {
        raise limit_error()
      }
      buffer.write_bytesview(chunk[:])
    }
    buffer.to_bytes()
  } catch {
    @profiles.Structural(d) => raise @profiles.Structural(d)
    error => raise FileError("-", "\{error}")
  }
}

///|
async fn read_request(
  path : String,
  format : @profiles.Format?,
  limits : @profiles.Limits,
  label : String,
) -> @profiles.Export {
  let bytes = read_bytes(path, limits, label)
  @profiles.decode(
    bytes,
    input_format(path, bytes, format),
    limits~,
    path=label,
  )
}

///|
async fn write_atomic(
  path : String,
  bytes : Bytes,
  check : async (String) -> Bool,
) -> Bool {
  let dest = @path.Path(path)
  guard @env.rand(16) is Some(random) else {
    raise FileError(path, "could not generate a temporary filename")
  }
  let suffix = @base64.encode(random[:], padding=false, url_safe=true)
  let temp = dest.dirname().join(@path.Path(".otelprof-" + suffix)).to_string()
  let file = @fs.open(
    temp,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=384,
  ) catch {
    error => raise FileError(path, "could not create temporary file: \{error}")
  }
  errdefer @fs.remove(temp, allow_missing=true)
  {
    defer file.close()
    try {
      file.write(bytes)
      file.sync()
    } catch {
      error => raise FileError(path, "could not write temporary file: \{error}")
    }
  }
  let accepted = check(temp)
  if !accepted {
    @fs.remove(temp, allow_missing=true)
    return false
  }
  @fs.rename(temp, path, replace=true) catch {
    error => raise FileError(path, "could not commit temporary file: \{error}")
  }
  true
}

///|
async fn real_destination(path : String) -> String {
  let target = @path.Path(path)
  let parent = @fs.realpath(target.dirname().to_string())
  @path.Path(parent).join(@path.Path(target.basename().to_owned())).to_string()
}

///|
async fn check_report_destination(options : Options, path : String) -> Unit {
  let dest = try {
    let parent = @path.Path(path).dirname().to_string()
    guard @fs.kind(parent) == Directory else {
      raise FileError(path, "report parent must be a directory")
    }
    if @fs.exists(path) && @fs.kind(path) == Directory {
      raise FileError(path, "report destination is a directory")
    }
    real_destination(path)
  } catch {
    FileError(location, message) => raise FileError(location, message)
    error => raise FileError(path, "\{error}")
  }
  let reserved_paths = options.inputs.copy()
  if options.candidate is Some(candidate) {
    reserved_paths.push(candidate)
  }
  if options.output is Some(output) {
    reserved_paths.push(output)
  }
  for name in reserved_paths {
    let direct = real_destination(name) catch { _ => "" }
    let resolved = @fs.realpath(name) catch { _ => "" }
    if dest == direct || dest == resolved {
      raise Usage(
        "--report must have a distinct path from the input, candidate and output",
      )
    }
  }
}
