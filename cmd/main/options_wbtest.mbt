///|
test "help and version flags respect subcommands and positional separator" {
  assert_true(help_requested(["otelprof", "--help"]))
  assert_true(help_requested(["otelprof", "-h"]))
  assert_true(help_requested(["otelprof", "help", "merge"]))
  assert_true(help_requested(["otelprof", "merge", "-h"]))
  assert_true(help_requested(["otelprof", "verify", "a.pb", "--help"]))
  assert_false(help_requested(["otelprof", "merge", "--", "--help"]))
  assert_false(help_requested(["otelprof", "bogus", "--help"]))
  assert_true(version_requested(["otelprof", "--version"]))
  assert_true(version_requested(["otelprof", "-V"]))
  assert_true(version_requested(["otelprof", "version"]))
  assert_false(version_requested(["otelprof", "merge", "--version"]))
}

///|
test "a single stdin dash is a positional input and two dashes are rejected" {
  let single = parse(["otelprof", "diff", "-", "fixtures/b.pb"])
  assert_eq(single.inputs, ["-", "fixtures/b.pb"])
  let one = parse(["otelprof", "fingerprint", "-", "--format", "pb"])
  assert_eq(one.inputs, ["-"])
  let bad = Ok(parse(["otelprof", "diff", "-", "-"])) catch {
    error => Err(error)
  }
  assert_true(
    bad is Err(Usage(message)) && message.contains("at most one input"),
  )
}

///|
test "diff summary options parse with a default top" {
  let options = parse([
    "otelprof", "diff", "a.pb", "b.pb", "--summary", "--top", "5",
  ])
  assert_true(options.summary)
  assert_eq(options.top, 5)
  let default_top = parse(["otelprof", "diff", "a.pb", "b.pb", "--summary"])
  assert_eq(default_top.top, 10)
  let no_summary = parse(["otelprof", "diff", "a.pb", "b.pb"])
  assert_false(no_summary.summary)
}
