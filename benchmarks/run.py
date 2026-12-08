#!/usr/bin/env python3
"""Measure the native CLI, including its verification re-read, in fresh processes."""
import argparse
import copy
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

ROOT = Path(__file__).resolve().parents[1]


def make_input(template, samples, unique, shared, side):
    payload = copy.deepcopy(template)
    dictionary = payload["dictionary"]
    strings = dictionary["stringTable"]
    functions = dictionary["functionTable"]
    locations = dictionary["locationTable"]
    stacks = dictionary["stackTable"]
    first_stack = len(stacks)
    for i in range(unique):
        label = "shared" if i < shared else f"side{side}"
        name = len(strings)
        strings.append(f"bench.{label}.{i}")
        fn = len(functions)
        functions.append({"nameStrindex": name, "filenameStrindex": 4})
        location = len(locations)
        locations.append({"address": str(65536+i), "lines": [{"functionIndex": fn}]})
        stacks.append({"locationIndices": [location]})
    profile = payload["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]
    example = profile["samples"][0]
    profile["samples"] = [
        dict(example, stackIndex=first_stack + i % unique, values=[str(i + 1)])
        for i in range(samples)
    ]
    return json.dumps(payload, separators=(",", ":")).encode()


def run_once(cli, inputs, output, report, verify):
    command = [cli, "merge", *inputs, "--output", output, "--report", report]
    if verify:
        command.append("--verify")
    with report.with_suffix(".stderr").open("wb") as errors:
        start = time.perf_counter()
        with subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=errors) as proc:
            _, status, rusage = os.wait4(proc.pid, 0)
            proc.returncode = os.waitstatus_to_exitcode(status)
            elapsed = time.perf_counter() - start
        if proc.returncode:
            raise RuntimeError(report.with_suffix(".stderr").read_text())
    # Darwin reports bytes, Linux reports KiB.
    rss = rusage.ru_maxrss if sys.platform == "darwin" else rusage.ru_maxrss * 1024
    measured = json.loads(report.read_text())["statistics"]["output"]
    return elapsed, rss, measured["samples"]


def measure(cli, label, inputs, overlap, reps, temp, verify=True):
    output = temp / "bench-output.pb"
    report = temp / "bench-report.json"
    rows = [run_once(cli, inputs, output, report, verify) for _ in range(reps)]
    return {
        "dataset": label,
        "verify": verify,
        "input_format": "Protobuf",
        "input_bytes": sum(p.stat().st_size for p in inputs),
        "samples": rows[0][2],
        "injected_dictionary_overlap": overlap,
        "elapsed_ms_median": round(statistics.median(row[0] for row in rows) * 1000, 2),
        "peak_rss_bytes_max": max(row[1] for row in rows),
        "output_bytes": output.stat().st_size,
        "repetitions": reps,
    }


def main(cli, interop, reps):
    fixture = ROOT / "fixtures" / "a.pb"
    template = json.loads(subprocess.check_output([interop, "dump", fixture]))
    with TemporaryDirectory(prefix="otelprof-bench-") as directory:
        temp = Path(directory)
        results = [measure(cli, "real_go_cpu", [ROOT / "fixtures" / "cpu.pb"], None, reps, temp)]
        for samples, unique, shared in [(500, 40, 36), (5000, 400, 40), (20000, 1500, 1350)]:
            inputs = []
            for side in (0, 1):
                json_input = temp / f"synthetic-{side}.json"
                json_input.write_bytes(make_input(template, samples, unique, shared, side))
                wire_input = json_input.with_suffix(".pb")
                subprocess.run(
                    [cli, "merge", json_input, "--output", wire_input],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True,
                )
                inputs.append(wire_input)
            results.append(measure(cli, f"synthetic_{samples * 2}", inputs, shared / unique, reps, temp))
        # One shared 96-frame stack, matching the 0.1.0 audit fixture.
        payload = json.loads((ROOT / "fixtures" / "candidate-correct.json").read_text())
        payload["resourceProfiles"] = payload["resourceProfiles"][:1]
        payload["dictionary"]["stackTable"][1]["locationIndices"] = [1] * 96
        profile = payload["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]
        sample = profile["samples"][0]
        profile["samples"] = [dict(sample, values=[str(i + 1)]) for i in range(2000)]
        deep_json, deep_pb = temp / "deep.json", temp / "deep.pb"
        deep_json.write_text(json.dumps(payload, separators=(",", ":")))
        subprocess.run([cli, "merge", deep_json, "--output", deep_pb],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        for verify in (False, True):
            results.append(measure(cli, "shared_stack_96", [deep_pb], None, reps, temp, verify=verify))
        print(json.dumps(results, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--interop", type=Path, required=True)
    parser.add_argument("--repetitions", type=int, default=3)
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    main(args.cli.resolve(), args.interop.resolve(), args.repetitions)
