"""Replay or capture real Go profiles and exercise a collector upgrade gate."""
import argparse
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / "_build/bin"
GO = BIN / "otelprof-interop"
CLI = BIN / "otelprof"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def call(*args, expected=0):
    p = subprocess.run(args, capture_output=True, timeout=60)
    require(p.returncode == expected, f"{args} returned {p.returncode}: {p.stderr[:500]!r}")
    return p.stdout


def save(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", help="capture this host's CPU and heap")
    live = parser.parse_args().live
    out = ROOT / "_build/profile-audit" / ("live" if live else "replay")
    out.mkdir(parents=True, exist_ok=True)
    require(GO.is_file() and CLI.is_file(), "Run scripts/check.sh first")

    def report(name, *args, expected=0):
        data = json.loads(call(CLI, *args, "--json", expected=expected))
        require(data["exit_code"] == expected, name+" report status mismatch")
        save(out/(name+".json"), data)
        return data

    source = out if live else ROOT/"fixtures"
    cpu, heap = source/"cpu.pb", source/"heap.pb"
    if live:
        call(GO, "capture", out/"cpu.pprof", cpu)
        call(GO, "capture-heap", out/"heap.pprof", heap)
    merged, reference = out/"merged.pb", out/"collector.pb"
    call(GO, "merge", reference, cpu, heap)
    report("merge", "merge", cpu, heap, "--verify", "--output", merged)
    baseline = json.loads(call(GO, "snapshot", cpu, heap))
    for name, candidate in (("collector", reference), ("moonbit", merged)):
        require(json.loads(call(GO, "snapshot", candidate)) == baseline, name+" snapshot changed")
        report(name+"-verify", "verify", cpu, heap, "--candidate", candidate)

    # Control for the Go ProtoJSON conversion before injecting exactly one bad reference.
    doc = json.loads(call(GO, "dump", merged))
    clean, bad = out/"clean.json", out/"rebound.json"
    save(clean, doc)
    report("clean-verify", "verify", cpu, heap, "--candidate", clean)
    rows = [r["scopeProfiles"][0]["profiles"][0]["samples"] for r in doc["resourceProfiles"]]
    sample = rows[0][0]
    old, new = sample["stackIndex"], rows[1][0]["stackIndex"]
    require(old != new, "need two different stacks")
    sample["stackIndex"] = new
    save(bad, doc)
    report("structure", "validate", bad)
    verdict = report("rejected", "verify", cpu, heap, "--candidate", bad, expected=1)
    errors = [d for d in verdict["diagnostics"] if d["severity"] == "error"]
    require(any(".samples[0].stack" in d["path"] for d in errors), "wrong fault location")
    for budget in [1, 1048576]:
        stats = report("diff-"+str(budget), "diff", clean, bad, "--summary",
                       "--max-diagnostic-bytes", str(budget), expected=1)["statistics"]
        require(stats["complete"] and not stats["equal"] and
                (stats["added"], stats["removed"], stats["changed"]) == (0, 0, 1),
                "wrong sample counts")
        groups = stats["summary"]["groups"]
        require(len(groups) == 1 and groups[0]["service_name"] == "otelprof-cpu-example"
                and groups[0]["changed"] == 1, "wrong affected service")
    repaired = out/"repaired.pb"
    report("recover", "merge", cpu, heap, "--verify", "--output", repaired)
    require(json.loads(call(GO, "snapshot", repaired)) == baseline, "rebuild did not recover inputs")
    result = dict(cpu=len(rows[0]), heap=len(rows[1]), original_stack=old, injected_stack=new,
                  changed=1, affected=groups[0], recovered=True)
    save(out/"result.json", result)
    print(json.dumps(result, ensure_ascii=False))
    print("Reports:", out)


if __name__ == "__main__":
    main()
