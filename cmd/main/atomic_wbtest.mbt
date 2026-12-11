///|
async test "a structurally valid but semantically changed re-read preserves the destination" {
  let directory = @fs.tmpdir(prefix="otelprof-atomic-")
  defer @fs.rmdir(directory, recursive=true)
  let path = @path.Path(directory).join(@path.Path("out.pb")).to_string()
  let limits = @profiles.Limits::default()
  let original = @profiles.decode(b"{}", ProtoJson)
  let changed_json =
    #|{"resourceProfiles":[{}],"dictionary":{"stringTable":[""],"mappingTable":[{}],"locationTable":[{}],"functionTable":[{}],"linkTable":[{}],"attributeTable":[{}],"stackTable":[{}]}}
  let changed = @profiles.decode(@utf8.encode(changed_json), ProtoJson)
  assert_true(@profiles.validate(changed).valid)
  let existing = @profiles.encode(original, Protobuf)
  @fs.write_file(path, existing)
  let committed = write_atomic(path, @profiles.encode(changed, Protobuf), async fn(
    temp,
  ) {
    let actual = read_request(temp, Some(Protobuf), limits, "candidate")
    let verdict = @profiles.verify_merge([original], actual)
    assert_false(verdict.valid)
    verdict.valid
  })
  assert_false(committed)
  assert_eq(read_bytes(path, limits, "output"), existing)
  assert_eq(@fs.readdir(directory, include_hidden=true), ["out.pb"])
}

///|
async test "a late report failure preserves an already verified and committed export" {
  let directory = @fs.tmpdir(prefix="otelprof-report-")
  defer @fs.rmdir(directory, recursive=true)
  let parent = @path.Path(directory)
  let source = parent.join(@path.Path("in.json")).to_string()
  let output = parent.join(@path.Path("out.pb")).to_string()
  let report_path = parent.join(@path.Path("report.json")).to_string()
  @fs.write_file(source, b"{}")
  let options = parse([
    "otelprof", "merge", source, "--output", output, "--report", report_path, "--verify",
    "--json",
  ])
  let report = Report::new(options.operation, options~)
  check_report_destination(options, report_path)
  execute(options, report)
  let committed = read_bytes(output, options.limits, "output")
  // Simulate a destination change between successful preflight and report rename.
  @fs.mkdir(report_path)
  report.save(report_path)
  assert_eq(report.status, 2)
  assert_eq(report.verification_stage, "passed")
  assert_eq(report.output_stage, "committed")
  assert_eq(report.report_stage, "failed")
  assert_eq(report.findings.result().diagnostics[0].code, "file_io")
  assert_eq(read_bytes(output, options.limits, "output"), committed)
  let children = @fs.readdir(directory, include_hidden=true)
  assert_eq(children.length(), 3)
  for name in ["in.json", "out.pb", "report.json"] {
    assert_true(children.contains(name))
  }
}
