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
