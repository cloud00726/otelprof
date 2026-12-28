///|
async fn run(args : Array[String]) -> Int32 {
  if help_requested(args) {
    @stdio.stdout.write(usage + "\n")
    return 0
  }
  if version_requested(args) {
    @stdio.stdout.write(
      "otelprof \{cli_version} (\{@profiles.protocol_baseline})\n",
    )
    return 0
  }
  let options = parse(args) catch {
    error => {
      let operation = args.get(1).unwrap_or("")
      let report = Report::new(operation)
      report.error(error)
      if json_requested(args) {
        @stdio.stdout.write(report.render())
      }
      print_diagnostics(report)
      if error is Usage(_) {
        @stdio.stderr.write(usage + "\n")
      }
      return report.status
    }
  }
  let report = Report::new(options.operation, options~)
  let mut destination_safe = true
  if options.report is Some(path) {
    check_report_destination(options, path) catch {
      error => {
        destination_safe = false
        report.report_stage = "failed"
        report.error(error)
      }
    }
  }
  if destination_safe {
    execute(options, report) catch {
      error => report.error(error)
    }
    if options.report is Some(path) {
      report.save(path)
    }
  }
  if options.json {
    @stdio.stdout.write(report.render())
  } else if options.operation == "diff" {
    @stdio.stdout.write(report.diff_summary())
    if options.summary {
      @stdio.stdout.write(report.summary_text())
    }
  } else if options.operation == "fingerprint" && report.status == 0 {
    @stdio.stdout.write(report.fingerprint_summary())
  } else if report.status == 0 {
    @stdio.stdout.write(
      "\{options.operation} ok (\{options.inputs.length()} input files)\n",
    )
    for name, value in report.statistics {
      @stdio.stdout.write("\{name} \{value.stringify()}\n")
    }
  }
  print_diagnostics(report)
  report.status
}

///|
async fn main {
  let status = run(@env.args())
  if status != 0 {
    @env.exit(status)
  }
}
