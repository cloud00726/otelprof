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

# 共享调用栈基准的默认深度与样本数。
STACK_DEPTHS = (96, 384)
STACK_SAMPLE_COUNT = 2000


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


def create_shared_stack_fixture(depth, sample_count=STACK_SAMPLE_COUNT):
    """Build the shared-stack profile.

    Every sample references a single stack whose ``locationIndices`` repeats the
    same location ``depth`` times (a deep stack shared by all samples).  A fresh
    payload is returned on every call so different depths never share in-place
    mutated data.
    """
    payload = json.loads((ROOT / "fixtures" / "candidate-correct.json").read_text())
    payload["resourceProfiles"] = payload["resourceProfiles"][:1]
    payload["dictionary"]["stackTable"][1]["locationIndices"] = [1] * depth
    profile = payload["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]
    sample = profile["samples"][0]
    profile["samples"] = [
        dict(sample, values=[str(i + 1)]) for i in range(sample_count)
    ]
    return payload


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


def _timing_fields(elapsed_ms, samples):
    median_ms = statistics.median(elapsed_ms)
    fields = {
        "elapsed_ms_median": round(median_ms, 2),
        "elapsed_ms_min": round(min(elapsed_ms), 2),
        "elapsed_ms_max": round(max(elapsed_ms), 2),
    }
    if median_ms > 0:
        fields["samples_per_second"] = round(samples * 1000 / median_ms, 2)
    return fields


def measure(cli, label, inputs, overlap, reps, temp, verify=True, stack_depth=None):
    output = temp / "bench-output.pb"
    report = temp / "bench-report.json"
    rows = [run_once(cli, inputs, output, report, verify) for _ in range(reps)]
    elapsed_ms = [row[0] * 1000 for row in rows]
    samples = rows[0][2]
    record = {
        "dataset": label,
        "verify": verify,
        "input_format": "Protobuf",
        "input_bytes": sum(p.stat().st_size for p in inputs),
        "samples": samples,
        "injected_dictionary_overlap": overlap,
        **_timing_fields(elapsed_ms, samples),
        "peak_rss_bytes_max": max(row[1] for row in rows),
        "output_bytes": output.stat().st_size,
        "repetitions": reps,
    }
    if stack_depth is not None:
        record["stack_depth"] = stack_depth
    return record


def validate_diff(stats, code, expected_equal):
    delta = 0 if expected_equal else (STACK_SAMPLE_COUNT + 1) // 2
    expected = (delta, delta, 0)
    counts = tuple(stats.get(k) for k in ("added", "removed", "changed"))
    if (stats.get("complete") is not True or stats.get("equal") is not expected_equal
            or code != int(not expected_equal) or counts != expected):
        raise RuntimeError(f"Unexpected diff: exit={code}, equal={stats.get('equal')}, "
                           f"complete={stats.get('complete')}, counts={counts}, "
                           f"expected equal={expected_equal}, counts={expected}")


def run_diff_once(cli, before, after, extra, outfile, expected_equal):
    command = [cli, "diff", before, after, "--json", *extra]
    start = time.perf_counter()
    with outfile.open("wb") as out:
        with subprocess.Popen(command, stdout=out, stderr=subprocess.DEVNULL) as proc:
            _, status, rusage = os.wait4(proc.pid, 0)
            proc.returncode = os.waitstatus_to_exitcode(status)
            elapsed = time.perf_counter() - start
    if proc.returncode not in (0, 1):
        raise RuntimeError(f"diff exited {proc.returncode}")
    rss = rusage.ru_maxrss if sys.platform == "darwin" else rusage.ru_maxrss * 1024
    doc = json.loads(outfile.read_text())
    validate_diff(doc["statistics"], proc.returncode, expected_equal)
    return elapsed, rss, doc


def measure_diff(cli, label, before, after, extra, reps, temp, *, expected_equal, stack_depth=None):
    outfile = temp / "diff-output.json"
    rows = [run_diff_once(cli, before, after, extra, outfile, expected_equal) for _ in range(reps)]
    doc = rows[0][2]
    stats = doc["statistics"]
    elapsed_ms = [row[0] * 1000 for row in rows]
    samples = stats["inputs"][0]["counts"]["samples"]
    record = {
        "dataset": label,
        "verify": True,
        "input_format": "Protobuf",
        "input_bytes": before.stat().st_size + after.stat().st_size,
        "samples": samples,
        "equal": stats["equal"],
        "added": stats["added"],
        "removed": stats["removed"],
        "changed": stats["changed"],
        "emitted_diagnostics": len(doc["diagnostics"]),
        **_timing_fields(elapsed_ms, samples),
        "peak_rss_bytes_max": max(row[1] for row in rows),
        "repetitions": reps,
    }
    if stack_depth is not None:
        record["stack_depth"] = stack_depth
    return record


def write_pb(cli, payload, json_path, pb_path, temp):
    """Serialize a JSON payload to Protobuf via a single-input merge."""
    json_path.write_text(json.dumps(payload, separators=(",", ":")))
    subprocess.run(
        [cli, "merge", json_path, "--output", pb_path],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True,
    )


def main(cli, interop, reps, stack_depths):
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
        # Shared-stack benchmarks at each configured depth.
        for depth in stack_depths:
            deep_json, deep_pb = temp / f"deep-{depth}.json", temp / f"deep-{depth}.pb"
            write_pb(cli, create_shared_stack_fixture(depth), deep_json, deep_pb, temp)
            for verify in (False, True):
                results.append(measure(
                    cli, f"shared_stack_{depth}", [deep_pb], None, reps, temp,
                    verify=verify, stack_depth=depth,
                ))
            results.append(measure_diff(
                cli, f"diff_equal_shared_stack_{depth}", deep_pb, deep_pb, [], reps, temp,
                expected_equal=True, stack_depth=depth,
            ))
        # Many semantic differences with a tiny diagnostic budget (96 frames,
        # matching the original benchmark input).
        payload2 = create_shared_stack_fixture(96)
        profile2 = payload2["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]
        for i, row in enumerate(profile2["samples"]):
            if i % 2 == 0:
                row["values"] = [str(10 ** 9 + i)]
        diff_json, diff_pb = temp / "deep-diff.json", temp / "deep-diff.pb"
        write_pb(cli, payload2, diff_json, diff_pb, temp)
        deep_json, deep_pb = temp / "deep-diff-before.json", temp / "deep-diff-before.pb"
        write_pb(cli, create_shared_stack_fixture(96), deep_json, deep_pb, temp)
        results.append(measure_diff(
            cli, "diff_different_tiny_budget", deep_pb, diff_pb,
            ["--max-diagnostic-bytes", "64"], reps, temp, expected_equal=False,
        ))
        return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--interop", type=Path, required=True)
    parser.add_argument("--repetitions", type=int, default=3)
    parser.add_argument(
        "--stack-depths", type=int, nargs="+", default=list(STACK_DEPTHS),
        metavar="DEPTH",
    )
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    if any(depth < 1 for depth in args.stack_depths):
        parser.error("--stack-depths values must be positive")
    cli = args.cli.resolve()
    interop = args.interop.resolve()
    if not cli.exists():
        parser.error(f"--cli does not exist: {cli}")
    if not interop.exists():
        parser.error(f"--interop does not exist: {interop}")
    results = main(cli, interop, args.repetitions, args.stack_depths)
    document = json.dumps(results, indent=2)
    print(document)
    if args.output is not None:
        args.output.write_text(document + "\n")
        print(f"benchmark results written to {args.output}", file=sys.stderr)
