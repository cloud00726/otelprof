"""Adversarial CLI checks and reproducible semantic comparisons."""
import copy
import json
import os
from pathlib import Path
import random
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/bin/otelprof"
A, B = (ROOT / "fixtures" / name for name in ("a.pb", "b.pb"))
GOOD = ROOT / "fixtures/candidate-correct.json"


class RegressionTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        self.output = self.work / "output.pb"
        self.report = self.work / "report.json"
        self.source = self.work / "candidate.json"
        self.doc = json.loads(GOOD.read_bytes())

    def cli(self, *args, code=0, data=b""):
        p = subprocess.run([CLI, *args, "--json"], capture_output=True,
                           input=data, cwd=self.work, timeout=15)
        self.assertEqual(p.returncode, code, (args, p.stderr[:500]))
        result = json.loads(p.stdout)
        self.assertEqual(result["exit_code"], code)
        return result

    def test_invalid_references_all_commands(self):
        sample = self.doc["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]["samples"][0]
        for index in (-1, 0, 999):
            sample["stackIndex"] = index
            self.source.write_text(json.dumps(self.doc))
            expected = "required_reference" if index == 0 else "index_out_of_range"
            for args in [
                ("validate", self.source), ("inspect", self.source),
                ("diff", A, self.source), ("verify", A, B, "--candidate", self.source),
                ("merge", self.source, "--output", self.output, "--verify"),
                ("compact", self.source, "--output", self.output),
                ("fingerprint", self.source), ("fingerprint", self.source, "--relaxed-groups"),
            ]:
                with self.subTest(index=index, command=args):
                    result = self.cli(*args, code=1)
                    self.assertIn(expected, [d["code"] for d in result["diagnostics"]])
                    self.assertNotIn("digest", result["statistics"])
                    self.assertFalse(self.output.exists())

    def test_fingerprint_limits_and_report(self):
        for flag, reason in [("--max-dictionary-entries", "dictionary_limit"),
                             ("--max-input-bytes", "input_limit"),
                             ("--max-samples", "sample_limit"),
                             ("--max-total-input-bytes", "total_input_limit")]:
            with self.subTest(flag=flag):
                result = self.cli("fingerprint", GOOD, flag, "1", "--report", self.report, code=1)
                self.assertEqual(json.loads(self.report.read_bytes()), result)
                self.assertIn(reason, [d["code"] for d in result["diagnostics"]])
                self.assertNotIn("digest", result["statistics"])
        result = self.cli("fingerprint", GOOD, "--max-dictionary-entries", "1",
                          "--max-diagnostic-bytes", "1", code=1)
        self.assertFalse(result["diagnostics"])
        self.assertGreater(result["omitted_diagnostics"], 0)

    def test_preflight_before_read_or_write(self):
        self.output.write_bytes(b"keep")
        for args in [
            ("merge", "-", "-", "--output", self.output, "--verify"),
            ("merge", "--output", self.output, "--", "-", "-"),
            ("verify", "-", A, "--candidate", "-"),
            ("verify", "-", "-", "--candidate", GOOD),
            ("inspect", "-", "-"), ("compact", "-", "-", "--output", self.output),
            ("fingerprint", "-", "-"), ("diff", "-", "-"), ("validate", "-", "-"),
            ("diff", "missing.pb", B, "--top", "7"),
        ]:
            with self.subTest(args=args):
                # Hold stdin open. Any attempt to read it would block.
                with subprocess.Popen([CLI,args[0],"--report",self.report,"--json",*args[1:]],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, cwd=self.work) as p:
                    try:
                        self.assertEqual(p.wait(timeout=5), 2)
                    finally:
                        if p.poll() is None:
                            p.kill()
                    report = json.loads(p.stdout.read())
                    self.assertEqual(report["exit_code"], 2)
                    self.assertFalse(self.report.exists())
                    self.assertEqual(self.output.read_bytes(), b"keep")

    def test_single_stdin_and_top(self):
        self.cli("merge", "-", B, "--verify", "--output", self.output, data=A.read_bytes())
        self.cli("verify", A, B, "--candidate", "-", data=self.output.read_bytes())
        self.cli("verify", "-", B, "--candidate", GOOD, data=A.read_bytes())
        self.cli("compact", "-", "--output", self.output, data=A.read_bytes())
        self.cli("verify", A, "--candidate", self.output)
        self.cli("diff", A, B, "--top", "1", "--summary", code=1)

    def test_optimized_python_rejected(self):
        for args in [[sys.executable,"-O","-m","tests.acceptance","--help"],
                     [sys.executable,"-OO","-m","tests.release_checks","--help"],
                     ["scripts/demo.sh",str(CLI)], ["scripts/check.sh","--quick"]]:
            with self.subTest(args=args):
                p = subprocess.run(args, cwd=ROOT, capture_output=True, timeout=8,
                                   env=dict(os.environ, PYTHONOPTIMIZE="1"))
                self.assertNotEqual(p.returncode, 0)
                self.assertIn(b"Python assertions", p.stderr)

    def test_seeded_semantics(self):
        rng = random.Random(20261228)
        for i in range(60):
            with self.subTest(case=i):
                doc = copy.deepcopy(self.doc)
                rng.shuffle(doc["resourceProfiles"])
                for resource in doc["resourceProfiles"]:
                    rng.shuffle(resource["resource"]["attributes"])
                    rng.shuffle(resource["scopeProfiles"][0]["profiles"][0]["samples"])
                doc["dictionary"]["stringTable"].extend("extra"+str(j) for j in range(i%9))
                samples = doc["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]["samples"]
                if i%3 == 1:
                    samples.pop()
                elif i%3 == 2:
                    samples[0]["values"][0] = str(11111+i)
                self.source.write_text(json.dumps(doc))
                expected = int(i%3 != 0)
                self.cli("verify", A, B, "--candidate", self.source, code=expected)
                stats = self.cli("diff", GOOD, self.source, "--summary", "--top", "1",
                                 "--max-diagnostic-bytes", "1", code=expected)["statistics"]
                self.assertTrue(stats["complete"])
                self.assertEqual(stats["equal"], not expected)
                # An ambiguous replacement of one duplicate is a removal and an addition.
                counts = tuple(stats[k] for k in ("added", "removed", "changed"))
                self.assertEqual(counts, [(0,0,0), (0,1,0), (1,1,0)][i%3])
                summary = stats["summary"]
                for key in ("added","removed","changed"):
                    self.assertEqual(stats[key], summary["remaining_"+key] +
                                     sum(g[key] for g in summary["groups"]))
                self.cli("compact", self.source, "--output", self.output)
                self.cli("verify", self.source, "--candidate", self.output)


if __name__ == "__main__":
    unittest.main()
