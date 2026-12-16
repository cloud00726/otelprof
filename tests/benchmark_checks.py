#!/usr/bin/env python3
"""Structural and parameter checks for benchmarks/run.py.

这些检查只验证共享调用栈 fixture 的构造、参数校验和失败处理，
不执行耗时的性能测量，可安全加入 scripts/check.sh。
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "benchmarks"))
import run  # noqa: E402


class DiffVerdictTests(unittest.TestCase):
    def test_reject_inconsistent_reports(self):
        for equal, delta, code in [(True, 0, 0), (False, 1000, 1)]:
            stats = dict(complete=True, equal=equal, added=delta, removed=delta, changed=0)
            run.validate_diff(stats, code, equal)
            for key in stats:
                with self.subTest(equal=equal, key=key), self.assertRaises(RuntimeError):
                    run.validate_diff(dict(stats, **{key: not stats[key]}), code, equal)
            with self.assertRaises(RuntimeError):
                run.validate_diff(stats, 1 - code, equal)


class SharedStackFixtureTests(unittest.TestCase):
    def test_default_stack_depths(self):
        self.assertEqual(run.STACK_DEPTHS, (96, 384))
        self.assertEqual(run.STACK_SAMPLE_COUNT, 2000)

    def _locations(self, depth):
        return run.create_shared_stack_fixture(depth)["dictionary"]["stackTable"][1]["locationIndices"]

    def test_stack_depth_96(self):
        self.assertEqual(len(self._locations(96)), 96)

    def test_stack_depth_384(self):
        self.assertEqual(len(self._locations(384)), 384)

    def test_sample_count_is_2000(self):
        for depth in (96, 384):
            fixture = run.create_shared_stack_fixture(depth)
            samples = fixture["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]["samples"]
            self.assertEqual(len(samples), 2000)

    def test_depth_fixtures_are_independent(self):
        a = run.create_shared_stack_fixture(96)
        b = run.create_shared_stack_fixture(384)
        a["dictionary"]["stackTable"][1]["locationIndices"].append(999)
        self.assertEqual(len(a["dictionary"]["stackTable"][1]["locationIndices"]), 97)
        self.assertEqual(len(b["dictionary"]["stackTable"][1]["locationIndices"]), 384)

    def test_original_fixture_not_modified(self):
        original = json.loads((ROOT / "fixtures" / "candidate-correct.json").read_text())
        before = original["dictionary"]["stackTable"][1]["locationIndices"]
        run.create_shared_stack_fixture(96)
        run.create_shared_stack_fixture(384)
        after = json.loads((ROOT / "fixtures" / "candidate-correct.json").read_text())
        self.assertEqual(after["dictionary"]["stackTable"][1]["locationIndices"], before)


class TimingFieldsTests(unittest.TestCase):
    def test_timing_fields_are_correct_and_json_serializable(self):
        fields = run._timing_fields([10.0, 20.0, 30.0], 2000)
        self.assertEqual(fields["elapsed_ms_median"], 20.0)
        self.assertEqual(fields["elapsed_ms_min"], 10.0)
        self.assertEqual(fields["elapsed_ms_max"], 30.0)
        self.assertEqual(fields["samples_per_second"], 100000.0)
        json.dumps(fields)  # 必须可序列化


class ArgumentValidationTests(unittest.TestCase):
    def run_cli(self, *extra):
        return subprocess.run(
            [sys.executable, "-B", str(ROOT / "benchmarks" / "run.py"),
             "--cli", "missing-cli", "--interop", "missing-interop", *extra],
            capture_output=True, text=True,
        )

    def test_repetitions_zero_rejected(self):
        result = self.run_cli("--repetitions", "0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("positive", result.stderr)

    def test_repetitions_negative_rejected(self):
        result = self.run_cli("--repetitions=-1")
        self.assertNotEqual(result.returncode, 0)

    def test_stack_depth_zero_rejected(self):
        result = self.run_cli("--stack-depths", "0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("positive", result.stderr)

    def test_stack_depth_negative_rejected(self):
        result = self.run_cli("--stack-depths=-1")
        self.assertNotEqual(result.returncode, 0)


class FailureNotMisreportedTests(unittest.TestCase):
    def test_run_once_raises_on_command_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            temp = Path(directory)
            # 使用 Python 解释器充当“CLI”，它无法执行 `merge` 子命令，
            # 因而必然以非零退出码结束；run_once 必须抛错而不是记录成功。
            with self.assertRaises(RuntimeError):
                run.run_once(
                    sys.executable,
                    [temp / "in.pb"], temp / "out.pb", temp / "report.json", verify=False,
                )


if __name__ == "__main__":
    unittest.main(verbosity=2)
