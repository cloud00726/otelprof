"""Check test sensitivity in an isolated copy. Never mutate the checkout."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
# Each single edit changes observable semantics and must compile independently.
PROBES = [
    ("verify", "keys.sort()\n  let identity", "ignore(keys)\n  let identity", "ordered children"),
    ("verify", "counted.changed += 1", "counted.changed += 2", "double-count changes"),
    ("summary", "remaining_changed += entry.6", "remaining_changed += entry.5", "wrong tail column"),
    ("merge", "total >= limits.max_dictionary_entries", "total > limits.max_dictionary_entries", "one extra dictionary row"),
    ("codec", "guard depth <= 64", "guard depth < 64", "reject depth 64"),
    ("types", "self.omitted += validation.omitted_diagnostics", "self.omitted += 0", "lose omitted diagnostics"),
]


def run(work):
    proc = subprocess.run(["moon", "test", "--target", "native", "src"], cwd=work,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=180)
    match = re.search(r"Total tests: (\d+), passed: (\d+), failed: (\d+)", proc.stdout)
    if not match or not int(match[1]) or int(match[1]) != int(match[2])+int(match[3]):
        raise RuntimeError("Invalid test run, not a detected mutant\n"+proc.stdout[-1200:])
    return proc.returncode, int(match[1]), int(match[3]), proc.stdout


def main():
    with tempfile.TemporaryDirectory(prefix="otelprof-mutants-") as tmp:
        work = Path(tmp)
        shutil.copy2(ROOT/"moon.mod", work)
        shutil.copytree(ROOT/"src", work/"src")
        code, total, failures, log = run(work)
        if code or failures:
            raise RuntimeError(log[-1200:])
        print(f"Control: {total} passed", flush=True)
        survivors = []
        for module, old, new, label in PROBES:
            path = work/"src"/(module+".mbt")
            source = path.read_text()
            if source.count(old) != 1:
                raise RuntimeError("Stale mutation anchor: "+label)
            path.write_text(source.replace(old, new))
            try:
                code, count, failures, log = run(work)
            finally:
                path.write_text(source)
            if count != total or bool(code) != bool(failures):
                raise RuntimeError(log[-1200:])
            if not failures:
                survivors.append(label)
            print(f"{label}: {failures} failing tests", flush=True)
        if survivors:
            raise SystemExit("Survived: "+", ".join(survivors))
        print(f"Detected {len(PROBES)}/{len(PROBES)} selected implementation faults")


if __name__ == "__main__":
    main()
