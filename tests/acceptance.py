#!/usr/bin/env python3
"""End-to-end acceptance against the native binary and Collector pdata."""
if not __debug__:
    raise SystemExit("Python assertions required: disable -O, -OO and PYTHONOPTIMIZE")

import argparse
import base64
import copy
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def run(program, *args, code=0):
    assert all(isinstance(arg, (str, int, Path)) for arg in args), "CLI arguments must be scalars or paths"
    command = [str(program), *map(str, args)]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != code:
        raise AssertionError(
            f"{command}\nexit={result.returncode} expected={code}\n"
            f"stdout={result.stdout}\nstderr={result.stderr}"
        )
    return result.stdout


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    return path


def profile(payload, batch=0):
    return payload["resourceProfiles"][batch]["scopeProfiles"][0]["profiles"][0]


def records(payload, batch=0):
    return profile(payload, batch)["samples"]


def contains_code(report, code, path_fragment=""):
    return next(
        (item for item in report["diagnostics"]
         if item["code"] == code and path_fragment in item["path"]),
        None,
    )



def nested_export(depth):
    """Build matching JSON and Protobuf without encoding through otelprof."""
    def varint(n):
        out = bytearray()
        while n > 127:
            out.append((n & 127) | 128)
            n >>= 7
        out.append(n)
        return bytes(out)

    def field(n, payload):
        return varint(n * 8 + 2) + varint(len(payload)) + payload

    names = ("mappingTable", "locationTable", "functionTable", "linkTable",
             "stringTable", "attributeTable", "stackTable")
    dictionary = {name: [""] if name == "stringTable" else [{}] for name in names}
    value, wire = {"stringValue": "leaf"}, field(1, b"leaf")
    # Root is depth zero. ResourceProfiles, Resource, KeyValue and AnyValue
    # bring the string-valued leaf to depth four.
    remaining = depth - 4
    if remaining % 2:
        value = {"kvlistValue": {"values": [{"key": "nested", "value": value}]}}
        wire = field(6, field(1, field(1, b"nested") + field(2, wire)))
        remaining -= 3
    for _ in range(remaining // 2):
        value = {"arrayValue": {"values": [value]}}
        wire = field(5, field(1, wire))
    resource = {"attributes": [{"key": "depth", "value": value}]}
    return (
        {"resourceProfiles": [{"resource": resource}], "dictionary": dictionary},
        field(1, field(1, field(1, field(1, b"depth") + field(2, wire))))
        + field(2, b"".join(field(n, b"") for n in range(1, 8))),
    )


def check_boundaries(report, temp, a, b):
    for depth in (63, 64, 65):
        data, wire = nested_export(depth)
        json_input = write_json(temp / f"depth-{depth}.json", data)
        pb_input = temp / f"depth-{depth}.pb"
        pb_input.write_bytes(wire)
        for source in (json_input, pb_input):
            result = report("validate", source, code=int(depth == 65))
            assert bool(contains_code(result, "nesting_limit")) == (depth == 65)
            for extension in ("pb", "json"):
                for flags in ((), ("--verify",)):
                    target = temp / f"boundary-{source.suffix[1:]}.{extension}"
                    target.write_bytes(b"old target")
                    report("merge", source, "--output", target, *flags, code=int(depth == 65))
                    if depth <= 64:
                        report("verify", source, "--candidate", target)
                    else:
                        assert target.read_bytes() == b"old target"
                        assert not list(temp.glob(".otelprof-*"))
    limit = max(a.stat().st_size, b.stat().st_size)
    for extension in ("pb", "json"):
        for flags in ((), ("--verify",)):
            target = temp / f"oversize.{extension}"
            rejected = report("merge", a, b, "--output", target, *flags, "--max-input-bytes", limit, code=1)
            assert contains_code(rejected, "input_limit")
            assert rejected["statistics"]["output_committed"] is False
            assert not target.exists() and not list(temp.glob(".otelprof-*"))
    probe = temp / "bytes-at-limit.pb"
    report("merge", a, b, "--output", probe)
    report("merge", a, b, "--output", probe, "--verify", "--max-input-bytes", probe.stat().st_size)


def check_pairing(report, temp, template):
    def scope(value):
        return value["resourceProfiles"][0]["scopeProfiles"][0]

    def errors(doc):
        return [d for d in doc["diagnostics"] if d["severity"] == "error"]

    original = copy.deepcopy(template)
    original["resourceProfiles"] = original["resourceProfiles"][:1]
    scope(original)["profiles"].append(copy.deepcopy(profile(original)))
    for i, row in enumerate(scope(original)["profiles"]):
        row["profileId"] = base64.b64encode(bytes([i + 1]) * 16).decode()
    source = write_json(temp / "pair-source.json", original)
    candidate = copy.deepcopy(original)
    scope(candidate)["profiles"].reverse()
    target = write_json(temp / "pair-candidate.json", candidate)
    for flags in ((), ("--relaxed-groups",)):
        report("verify", source, "--candidate", target, *flags)
    for i, row in enumerate(scope(candidate)["profiles"]):
        row["durationNano"] = str(400 + i)
    write_json(target, candidate)
    for flags in ((), ("--relaxed-groups",)):
        found = errors(report("verify", source, "--candidate", target, *flags, code=1))
        assert len(found) == 2 and all(d["path"].endswith(".duration_nano") for d in found), found
        for d in found:
            i = int(d["actual"]) - 400
            assert f".profiles[{1-i}]." in d["source"] and f".profiles[{i}]." in d["candidate"], d

    for with_duplicate in (False, True):
        left = copy.deepcopy(original)
        rows = scope(left)["profiles"]
        for row in rows:
            if with_duplicate:
                row["profileId"] = rows[0]["profileId"]
            else:
                row.pop("profileId")
        # Leave one exact match. A duplicated ID in the original sibling sets
        # must not become a reliable anchor after the exact match is removed.
        right = copy.deepcopy(left)
        changed = scope(right)["profiles"][1]
        changed["durationNano"] = "700"
        changed["samples"][0]["values"] = ["74"]
        write_json(source, left)
        write_json(target, right)
        for flags in ((), ("--relaxed-groups",)):
            found = errors(report("verify", source, "--candidate", target, *flags, code=1))
            assert {d["code"] for d in found} == {"missing_record", "added_record"}, found

    # A new unique ID is a replacement even when its samples are identical.
    write_json(source, original)
    replacement = copy.deepcopy(original)
    scope(replacement)["profiles"][0]["profileId"] = base64.b64encode(bytes([9]) * 16).decode()
    write_json(target, replacement)
    for flags in ((), ("--relaxed-groups",)):
        found = errors(report("verify", source, "--candidate", target, *flags, code=1))
        assert {d["code"] for d in found} == {"missing_record", "added_record"}, found

    # A unique equal child collection provides an anchor for a Profile without an ID.
    left = copy.deepcopy(original)
    rows = scope(left)["profiles"]
    for row in rows:
        row.pop("profileId")
    rows[1]["samples"][0]["values"] = ["23"]
    right = copy.deepcopy(left)
    scope(right)["profiles"].reverse()
    scope(right)["profiles"][0]["durationNano"] = "710"
    write_json(source, left)
    write_json(target, right)
    found = errors(report("verify", source, "--candidate", target, code=1))
    assert len(found) == 1 and found[0]["path"].endswith(".duration_nano"), found
    assert ".profiles[1]." in found[0]["source"] and ".profiles[0]." in found[0]["candidate"]


def check_report_stages(cli, report, temp, a, b):
    for args in (("--help",), ("-h",), ("help",), ("merge", "-h"), ("verify", a, "--help")):
        helped = subprocess.run([cli, *args], capture_output=True, text=True)
        assert helped.returncode == 0 and "Exit status:" in helped.stdout and helped.stderr == ""
    version = next(
        line.split('"')[1] for line in (ROOT / "moon.mod").read_text().splitlines()
        if line.startswith('version = "')
    )
    module = next(
        line.split('"')[1] for line in (ROOT / "moon.mod").read_text().splitlines()
        if line.startswith('name = "')
    )
    assert f'"{module}@{version}"' in (ROOT / "examples/consumer/moon.mod").read_text()
    for args in (("--version",), ("-V",), ("version",)):
        versioned = subprocess.run([cli, *args], capture_output=True, text=True)
        assert versioned.returncode == 0 and versioned.stdout.startswith(f"otelprof {version} ") and versioned.stderr == ""
    positional_help = subprocess.run([cli, "validate", "--", "--help"], capture_output=True, text=True)
    assert positional_help.returncode == 2 and "error file_io --help:" in positional_help.stderr

    output = temp / "report-output.pb"
    bad_report = temp / "usage-must-not-write.json"
    failed = subprocess.run(
        [cli, "merge", a, "--report", bad_report, "--json"], capture_output=True, text=True,
    )
    assert failed.returncode == 2 and "error usage" in failed.stderr
    assert contains_code(json.loads(failed.stdout), "usage") and not bad_report.exists()
    separated = subprocess.run(
        [cli, "merge", "--", "--json"], capture_output=True, text=True,
    )
    assert separated.returncode == 2 and separated.stdout == "" and "error usage" in separated.stderr

    directory = temp / "report-directory"
    directory.mkdir()
    for path in (directory, temp / "no-parent" / "report.json", a, output):
        rejected = report("merge", a, b, "--output", output, "--report", path, "--verify", code=2)
        assert rejected["stages"] == {"verification": "skipped", "output": "skipped", "report": "failed"}
        assert not output.exists() and not list(temp.glob(".otelprof-*"))

    rejected = report("verify", a, "--candidate", b, "--report", b, code=2)
    assert rejected["stages"]["verification"] == "skipped"
    assert rejected["stages"]["report"] == "failed"

    requested = temp / "success-report.json"
    success = run(cli, "merge", a, b, "--output", output, "--verify", "--report", requested, "--json")
    assert success == requested.read_text()
    assert json.loads(success)["stages"] == {"verification": "passed", "output": "committed", "report": "written"}
    assert report("verify", a, b, "--candidate", output)["stages"]["verification"] == "passed"



def varint(n):
    out = bytearray()
    while n > 127:
        out.append((n & 127) | 128)
        n >>= 7
    out.append(n)
    return bytes(out)


def read_varint(data, offset):
    value = 0
    for shift in range(0, 70, 7):
        byte = data[offset]
        offset += 1
        value |= (byte & 127) << shift
        if byte < 128:
            return value, offset
    raise AssertionError("varint exceeds 64 bits")


def wire_field(number, wire, body):
    tag = varint(number * 8 + wire)
    return tag + (varint(len(body)) if wire == 2 else b"") + body


def wire_fields(data):
    offset = 0
    while offset < len(data):
        tag, offset = read_varint(data, offset)
        wire = tag % 8
        start = offset
        if wire == 0:
            _, offset = read_varint(data, offset)
        elif wire == 1:
            offset += 8
        elif wire == 2:
            length, start = read_varint(data, offset)
            offset = start + length
        elif wire == 5:
            offset += 4
        else:
            raise AssertionError(f"unexpected wire type {wire}")
        assert offset <= len(data)
        yield tag // 8, wire, data[start:offset]


def wire_variant(data, schema, mode):
    """Rewrite tags independently of the otelprof schema or codec."""
    output = bytearray()
    for number, wire, body in wire_fields(data):
        field = schema.get(number)
        if isinstance(field, dict):
            body = wire_variant(body, field, mode)
        elif isinstance(field, int):
            assert wire == 2
            values = []
            offset = 0
            while offset < len(body):
                end = read_varint(body, offset)[1] if field == 0 else offset + 8
                assert end <= len(body)
                values.append(body[offset:end])
                offset = end
            for i, value in enumerate(values):
                packed = mode == "packed" or (mode == "mixed" and i % 2 == 0)
                output.extend(wire_field(number, 2 if packed else field, value))
            continue
        output.extend(wire_field(number, wire, body))
    return bytes(output)


def check_wire_variants(cli, go, report, temp, a):
    template = json.loads(run(go, "dump", a))
    profile(template)["samples"][0]["values"] = ["-9223372036854775808", "2", "9223372036854775807", "-1"]
    profile(template)["samples"][0]["timestampsUnixNano"] = ["1", "2", "3", "18446744073709551615"]
    template["dictionary"]["stackTable"][1]["locationIndices"] = [1, 2, 1, 2]
    source = write_json(temp / "wire-source.json", template)
    native = temp / "wire-native.pb"
    report("merge", source, "--output", native, "--verify")
    schema = {1: {2: {2: {2: {2: 0, 4: 0, 5: 1}, 11: 0}}},
              2: {1: {5: 0}, 2: {4: 0}, 7: {1: 0}}}
    reference = run(go, "snapshot", native)
    for mode in ("packed", "unpacked", "mixed"):
        candidate = temp / f"wire-{mode}.pb"
        candidate.write_bytes(wire_variant(native.read_bytes(), schema, mode))
        go_normalized = temp / "wire-go-canonical.pb"
        run(go, "canonical-wire", candidate, go_normalized)
        assert run(go, "snapshot", go_normalized) == reference
        report("verify", source, "--candidate", candidate)
        normalized = temp / "wire-normalized.pb"
        report("merge", candidate, "--output", normalized, "--verify")
        assert normalized.read_bytes() == native.read_bytes()
    mixed = temp / "wire-mixed.pb"
    mixed.write_bytes(mixed.read_bytes() + wire_field(15, 0, b"\x01"))
    assert contains_code(report("validate", mixed, code=2), "unknown_field", "#15")


def check_budgets(report, temp, a, b, candidate, changed):
    target = temp / "budget-output.pb"
    target.write_bytes(b"previous output")
    aggregate = a.stat().st_size + b.stat().st_size
    for flag, cap, error in (
        ("--max-total-input-bytes", aggregate - 1, "total_input_limit"),
        ("--max-samples", 3, "sample_limit"),
    ):
        rejection = report("merge", a, b, "--output", target, flag, cap, code=1)
        assert contains_code(rejection, error, "input[1]")
        assert target.read_bytes() == b"previous output"
    report("merge", a, b, "--output", target, "--verify", "--max-total-input-bytes", aggregate, "--max-samples", 4)
    for flag, cap, error in (
        ("--max-total-input-bytes", aggregate, "total_input_limit"),
        ("--max-samples", 7, "sample_limit"),
    ):
        rejection = report("verify", a, b, "--candidate", candidate, flag, cap, code=1)
        assert contains_code(rejection, error, "candidate")
    report("validate", a, b, "--max-total-input-bytes", 1, "--max-samples", 1)
    suppressed = report("verify", a, b, "--candidate", changed, "--max-diagnostic-bytes", 1, code=1)
    assert suppressed["diagnostics"] == [] and suppressed["omitted_diagnostics"] > 0
    capped = report("verify", a, b, "--candidate", changed, "--max-diagnostic-bytes", 900, code=1)
    size = sum(len(json.dumps(d, ensure_ascii=False, separators=(",", ":")).encode()) for d in capped["diagnostics"])
    assert 0 < size <= 900 and not list(temp.glob(".otelprof-*"))


def check_diff(cli, go, report, temp, a, b, good):
    def scope(value):
        return value["resourceProfiles"][0]["scopeProfiles"][0]

    before = write_json(temp / "diff-before.json", good)
    equal = report("diff", a, a)
    stats = equal["statistics"]
    assert stats["complete"] is True and stats["equal"] is True
    assert stats["grouping"] == "strict"
    assert (stats["added"], stats["removed"], stats["changed"]) == (0, 0, 0)
    assert equal["diagnostics"] == [] and equal["exit_code"] == 0

    different = report("diff", a, b, code=1)
    stats = different["statistics"]
    assert stats["complete"] is True and stats["equal"] is False
    assert (stats["added"], stats["removed"], stats["changed"]) == (1, 1, 0)
    swapped = report("diff", b, a, code=1)["statistics"]
    assert (swapped["added"], swapped["removed"]) == (stats["removed"], stats["added"])

    text = subprocess.run([cli, "diff", a, b], capture_output=True, text=True)
    assert text.returncode == 1
    assert text.stdout == "diff not equal: added 1, removed 1, changed 0\n"
    assert "added_record" in text.stderr and "missing_record" in text.stderr
    assert subprocess.run([cli, "diff", a, a], capture_output=True, text=True).stdout == "diff equal\n"
    assert subprocess.run([cli, "diff", a, b, "--max-diagnostic-bytes", "1"],
                          capture_output=True, text=True).stdout == \
        "diff not equal: added 1, removed 1, changed 0 (2 diagnostics omitted)\n"

    duplicate = copy.deepcopy(good)
    records(duplicate).append(copy.deepcopy(records(duplicate)[0]))
    dup_path = write_json(temp / "diff-duplicate.json", duplicate)
    dup = report("diff", before, dup_path, code=1)["statistics"]
    assert dup["complete"] and not dup["equal"]
    assert (dup["added"], dup["removed"], dup["changed"]) == (1, 0, 0)
    for flags in (("--max-diagnostic-bytes", "1"), ("--max-diagnostics", "1")):
        capped = report("diff", before, dup_path, *flags, code=1)
        assert capped["statistics"]["added"] == 1
        assert len(capped["diagnostics"]) <= 1 and len(capped["diagnostics"]) + capped["omitted_diagnostics"] == 1

    stale_path = temp / "candidate-stale-resource.json"
    stale = report("diff", before, stale_path, code=1)
    assert stale["statistics"]["complete"] and stale["statistics"]["changed"] == 1
    capped = report("diff", before, stale_path, "--max-diagnostic-bytes", "1", code=1)
    assert capped["statistics"]["changed"] == 1 and capped["statistics"]["equal"] is False

    replacement = copy.deepcopy(good)
    records(replacement)[0]["stackIndex"] = records(good, 1)[0]["stackIndex"]
    records(replacement)[0]["values"][0] = "99"
    path = write_json(temp / "diff-replace.json", replacement)
    replaced = report("diff", before, path, code=1)["statistics"]
    assert (replaced["added"], replaced["removed"], replaced["changed"]) == (1, 1, 0)

    identified = copy.deepcopy(good)
    profile(identified)["profileId"] = base64.b64encode(bytes([9]) * 16).decode()
    profile(identified, 1)["profileId"] = base64.b64encode(bytes([10]) * 16).decode()

    second = profile(identified, 1)
    identified["resourceProfiles"].pop()
    scope(identified)["profiles"].append(second)
    identified_path = write_json(temp / "diff-identified.json", identified)

    two_fields = copy.deepcopy(identified)
    profile(two_fields)["durationNano"] = "41"
    profile(two_fields)["period"] = "5"
    path = write_json(temp / "diff-two-fields.json", two_fields)
    found = [d for d in report("diff", identified_path, path, code=1)["diagnostics"] if d["severity"] == "error"]
    assert report("diff", identified_path, path, code=1)["statistics"]["changed"] == 1
    assert {d["path"].split(".")[-1] for d in found} >= {"duration_nano", "period"}, found

    two_records = copy.deepcopy(identified)
    profile(two_records)["durationNano"] = "41"
    scope(two_records)["profiles"][1]["durationNano"] = "42"
    path = write_json(temp / "diff-two-records.json", two_records)
    assert report("diff", identified_path, path, code=1)["statistics"]["changed"] == 2

    reordered = copy.deepcopy(two_records)
    scope(reordered)["profiles"].reverse()
    path = write_json(temp / "diff-reordered.json", reordered)
    found = [d for d in report("diff", identified_path, path, code=1)["diagnostics"] if d["severity"] == "error"]
    assert len(found) == 2 and {d["actual"] for d in found} == {"41", "42"}, found
    for d in found:
        i = int(d["actual"]) - 41
        assert f".profiles[{i}]." in d["source"] and f".profiles[{1 - i}]." in d["candidate"], d

    reordered_only = copy.deepcopy(identified)
    scope(reordered_only)["profiles"].reverse()
    path = write_json(temp / "diff-order-only.json", reordered_only)
    assert report("diff", identified_path, path)["statistics"]["equal"] is True

    renumbered = copy.deepcopy(good)
    stacks = renumbered["dictionary"]["stackTable"]
    stacks[1], stacks[2] = stacks[2], stacks[1]
    for batch in range(2):
        for row in records(renumbered, batch):
            row["stackIndex"] = 3 - row["stackIndex"]
    path = write_json(temp / "diff-renumbered.json", renumbered)
    assert report("diff", before, path)["statistics"]["equal"] is True

    empty_resource = copy.deepcopy(identified)
    empty_resource["resourceProfiles"].append({"schemaUrl": "https://example.com/empty"})
    empty_scope = copy.deepcopy(identified)
    empty_scope["resourceProfiles"][0]["scopeProfiles"].append(
        {"schemaUrl": "https://example.com/empty-scope"}
    )
    regrouped = copy.deepcopy(identified)
    split_scope = copy.deepcopy(scope(regrouped))
    split_scope["profiles"] = [scope(regrouped)["profiles"].pop()]
    regrouped["resourceProfiles"][0]["scopeProfiles"].append(split_scope)
    for name, candidate in (
        ("empty-resource", empty_resource),
        ("empty-scope", empty_scope),
        ("split-scope", regrouped),
    ):
        path = write_json(temp / f"diff-{name}.json", candidate)
        strict = report("diff", identified_path, path, code=1)["statistics"]
        assert strict["complete"] and not strict["equal"] and strict["grouping"] == "strict"
        relaxed = report("diff", identified_path, path, "--relaxed-groups")["statistics"]
        assert relaxed["complete"] and relaxed["equal"] and relaxed["grouping"] == "relaxed"
        assert (relaxed["added"], relaxed["removed"], relaxed["changed"]) == (0, 0, 0)

    go_json = temp / "go.unknown"
    assert report("diff", a, go_json)["statistics"]["equal"] is True
    assert report("diff", go_json, a)["statistics"]["equal"] is True
    plain_b, plain_j = temp / "plain.pbbytes", temp / "plain.jsonbytes"
    plain_b.write_bytes(a.read_bytes())
    plain_j.write_bytes(go_json.read_bytes())
    assert report("diff", plain_b, plain_j, "--format", "pb", "--candidate-format", "json")["statistics"]["equal"] is True

    for flag, total, error in (
        ("--max-total-input-bytes", 2 * a.stat().st_size, "total_input_limit"),
        ("--max-samples", 2 * len(records(json.loads(go_json.read_text()))), "sample_limit"),
    ):
        at_budget = report("diff", a, a, flag, total)["statistics"]
        assert at_budget["complete"] is True and at_budget["equal"] is True
        for cap in (1, total - 1):
            limited = report("diff", a, a, flag, cap, code=1)
            assert limited["statistics"]["complete"] is False
            assert contains_code(limited, error)
            assert not {"equal", "added", "removed", "changed"} & limited["statistics"].keys()

    truncated = temp / "truncated.pb"
    truncated.write_bytes(a.read_bytes()[:-1])
    bad = report("diff", a, truncated, code=1)
    assert bad["statistics"]["complete"] is False and contains_code(bad, "truncated_protobuf")
    unknown = temp / "unknown.pb"
    unknown.write_bytes(a.read_bytes() + b"\x78\x01")
    unknown_report = report("diff", a, unknown, code=2)
    assert unknown_report["statistics"]["complete"] is False
    assert contains_code(unknown_report, "unknown_field")
    assert report("diff", a, temp / "absent.pb", code=2)["statistics"]["complete"] is False
    usage = report("diff", a, code=2)
    assert usage["statistics"]["complete"] is False and contains_code(usage, "usage")
    assert report("diff", a, b, b, code=2)["statistics"]["complete"] is False

    invalid = copy.deepcopy(good)
    records(invalid)[0]["stackIndex"] = -1
    path = write_json(temp / "diff-invalid.json", invalid)
    invalid_report = report("diff", before, path, code=1)
    assert invalid_report["statistics"]["complete"] is False
    assert contains_code(invalid_report, "index_out_of_range")

    requested = temp / "diff-report.json"
    success = run(cli, "diff", a, b, "--report", requested, "--json", code=1)
    assert success == requested.read_text()
    saved = json.loads(requested.read_text())
    assert saved["statistics"]["added"] == 1
    assert json.loads(success)["stages"]["verification"] == "failed"
    assert report("diff", a, a)["stages"]["verification"] == "passed"


def check_fingerprint_and_summary(cli, report, temp, a, b, good):
    """0.9.0 CLI features end to end: stdin fingerprint parity, summary
    remainder accounting, tiny-budget summary invariance, duplicate stdin
    rejection and stdout/report file parity. All verdicts come from real
    subprocess runs of the native binary; no comparison logic is mocked."""
    # A. The semantic fingerprint of a file and of the same bytes on stdin
    # must agree on every semantic field; only the reported source path may
    # differ.
    from_file = report("fingerprint", a)
    file_stats = from_file["statistics"]
    assert (file_stats["algorithm"], file_stats["version"], file_stats["grouping"]) == (
        "SHA-256", 1, "strict")
    assert re.fullmatch(r"[0-9a-f]{64}", file_stats["digest"])
    from_stdin = subprocess.run(
        [cli, "fingerprint", "-", "--json"], input=a.read_bytes(), capture_output=True,
    )
    assert from_stdin.returncode == 0, (from_stdin.returncode, from_stdin.stdout, from_stdin.stderr)
    stdin_report = json.loads(from_stdin.stdout)
    assert stdin_report["report_version"] == 1 and stdin_report["exit_code"] == 0
    stdin_stats = stdin_report["statistics"]
    assert stdin_report["inputs"] == ["-"] and from_file["inputs"] == [str(a)]
    for key in ("algorithm", "version", "grouping", "digest", "resources", "profiles", "samples"):
        assert file_stats[key] == stdin_stats[key], key

    # B. --summary --top 1 truncation keeps the full counts auditable. The
    # fixture diff adds one record (svc-render resource) and removes one
    # (svc-parse resource); the top-1 view shows one group and carries the
    # rest in remaining_*. These fixture expectations are pinned in the
    # README and independently re-checked here.
    fixture = report("diff", a, b, "--summary", "--top", "1", code=1)
    fixture_stats = fixture["statistics"]
    assert fixture_stats["complete"] is True and fixture_stats["equal"] is False
    assert (fixture_stats["added"], fixture_stats["removed"], fixture_stats["changed"]) == (1, 1, 0)
    fixture_summary = fixture_stats["summary"]
    assert fixture_summary["top"] == 1 and fixture_summary["complete"] is True
    assert fixture_summary["total_groups"] == 2 and fixture_summary["remaining_groups"] == 1
    assert len(fixture_summary["groups"]) == 1
    assert (fixture_summary["remaining_added"], fixture_summary["remaining_removed"],
            fixture_summary["remaining_changed"]) == (1, 0, 0)
    shown = fixture_summary["groups"][0]
    assert shown["level"] == "resource" and shown["service_name"] == "svc-parse"
    assert (shown["added"], shown["removed"], shown["changed"]) == (0, 1, 0)
    assert len(fixture_summary["groups"]) + fixture_summary["remaining_groups"] == fixture_summary["total_groups"]
    assert sum(group["added"] for group in fixture_summary["groups"]) + fixture_summary["remaining_added"] == fixture_stats["added"]
    assert sum(group["removed"] for group in fixture_summary["groups"]) + fixture_summary["remaining_removed"] == fixture_stats["removed"]
    assert sum(group["changed"] for group in fixture_summary["groups"]) + fixture_summary["remaining_changed"] == fixture_stats["changed"]

    # A deterministic pair covering changed as well: unique sample
    # observations make pairing reliable, then one profile field changes, one
    # sample is removed, one sample stack is rebound and one sample
    # occurrence is added. Exactly one group is shown and at least one hidden
    # group carries a nonzero count.
    base = copy.deepcopy(good)
    for index, identifier in enumerate((bytes([9]), bytes([10]))):
        profile(base, index)["profileId"] = base64.b64encode(identifier * 16).decode()
    records(base, 0)[0]["values"][0] = "11"
    records(base, 0)[1]["values"][0] = "12"
    records(base, 1)[0]["values"][0] = "21"
    records(base, 1)[1]["values"][0] = "22"
    before = write_json(temp / "summary-before.json", base)
    after = copy.deepcopy(base)
    profile(after, 0)["durationNano"] = "41"
    records(after, 0).pop()
    records(after, 1)[0]["stackIndex"] = 1
    records(after, 1).append(copy.deepcopy(records(after, 1)[1]))
    after_path = write_json(temp / "summary-after.json", after)
    dynamic = report("diff", before, after_path, "--summary", "--top", "1", code=1)
    dynamic_stats = dynamic["statistics"]
    assert dynamic_stats["complete"] is True and dynamic_stats["equal"] is False
    assert (dynamic_stats["added"], dynamic_stats["removed"], dynamic_stats["changed"]) == (1, 1, 2)
    dynamic_summary = dynamic_stats["summary"]
    assert dynamic_summary["total_groups"] >= 2 and dynamic_summary["remaining_groups"] >= 1
    assert len(dynamic_summary["groups"]) == 1
    assert len(dynamic_summary["groups"]) + dynamic_summary["remaining_groups"] == dynamic_summary["total_groups"]
    assert sum(group["added"] for group in dynamic_summary["groups"]) + dynamic_summary["remaining_added"] == dynamic_stats["added"]
    assert sum(group["removed"] for group in dynamic_summary["groups"]) + dynamic_summary["remaining_removed"] == dynamic_stats["removed"]
    assert sum(group["changed"] for group in dynamic_summary["groups"]) + dynamic_summary["remaining_changed"] == dynamic_stats["changed"]
    assert dynamic_summary["remaining_added"] + dynamic_summary["remaining_removed"] + dynamic_summary["remaining_changed"] > 0

    # C. A one-byte diagnostic budget must not change the summary: identical
    # exit code, completion verdict, global counts and group listing; only
    # the detailed diagnostics are truncated.
    for label, before_path, after_target, expected in (
        ("fixture", a, b, (1, 1, 0)),
        ("dynamic", before, after_path, (1, 1, 2)),
    ):
        tiny = report("diff", before_path, after_target, "--summary", "--top", "1",
                      "--max-diagnostic-bytes", "1", code=1)
        tiny_stats = tiny["statistics"]
        assert tiny_stats["complete"] is True and tiny_stats["equal"] is False, label
        assert (tiny_stats["added"], tiny_stats["removed"], tiny_stats["changed"]) == expected, label
        normal = fixture_summary if label == "fixture" else dynamic_summary
        assert tiny_stats["summary"] == normal, label
        assert tiny["diagnostics"] == [] and tiny["omitted_diagnostics"] > 0, label

    # D. Two '-' inputs are rejected before any read: exit code 2, a JSON
    # report with a usage diagnostic, and no hang with an empty, closed
    # stdin (communicate(input="") closes the pipe after writing nothing).
    duplicated = subprocess.Popen(
        [cli, "diff", "-", "-", "--json"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        stdout, stderr = duplicated.communicate(input="", timeout=60)
    except subprocess.TimeoutExpired:
        duplicated.kill()
        duplicated.communicate()
        raise AssertionError("diff with two '-' inputs did not return")
    assert duplicated.returncode == 2, (duplicated.returncode, stdout, stderr)
    rejected = json.loads(stdout)
    assert rejected["report_version"] == 1 and rejected["exit_code"] == 2
    assert rejected["statistics"]["complete"] is False
    assert contains_code(rejected, "usage")

    # E. stdout and --report carry the same JSON: statistics, summary groups
    # and remaining counts agree, and the report stage is written while the
    # verification stage keeps the failed verdict.
    report_path = temp / "summary-report.json"
    written = subprocess.run(
        [cli, "diff", a, b, "--summary", "--top", "1", "--json", "--report", report_path],
        capture_output=True, text=True,
    )
    assert written.returncode == 1, (written.returncode, written.stdout, written.stderr)
    assert report_path.exists()
    saved_report = json.loads(report_path.read_text())
    assert saved_report == json.loads(written.stdout)
    assert saved_report["statistics"]["added"] == 1 and saved_report["statistics"]["removed"] == 1
    assert saved_report["statistics"]["summary"] == fixture_summary
    assert saved_report["stages"]["verification"] == "failed"
    assert saved_report["stages"]["report"] == "written"


def accept(cli, go, temp, update):
    count = 0

    def done(text):
        nonlocal count
        count += 1
        print(f"PASS {count:02} {text}", flush=True)

    def report(*args, code=0):
        data = json.loads(run(cli, *args, "--json", code=code))
        if data.get("report_version") != 1 or data.get("exit_code") != code:
            raise AssertionError(f"unexpected report version or status for {args}")
        return data

    run(go, "fixtures", temp)
    a, b = temp / "a.pb", temp / "b.pb"
    for name in (a, b):
        stored = ROOT / "fixtures" / name.name
        if update:
            stored.write_bytes(name.read_bytes())
        assert stored.read_bytes() == name.read_bytes(), f"refresh {stored.name}"

    sample = report("inspect", a, "--sample", "0/0/0/0")["statistics"]["sample"]
    stack = sample["sample"]["stack"]["locations"]
    assert [frame["lines"][0]["function"]["name"] for frame in stack] == ["parse", "app"]
    assert sample["sample"]["values"] == ["9007199254740993"]
    assert sample["sample"]["timestamps_unix_nano"] == ["1800000000000000001"]
    assert sample["sample"]["attributes"][0]["unit"] == "count"
    assert sample["sample"]["link"]["trace_id"]
    assert sample["profile"]["sample_type"]["unit"] == "nanoseconds"
    assert report("inspect", a, "--sample", "0/0/0/99", code=2)["diagnostics"][0]["code"] == "sample_selection"
    done("inspect expands selected sample, ordered frames, link and exact numbers")

    validation = temp / "validation.json"
    run(cli, "validate", a, b, "--report", validation)
    assert len(json.loads(validation.read_text())["statistics"]["inputs"]) == 2
    single = temp / "roundtrip.pb"
    report("merge", a, "--output", single, "--verify")
    assert run(go, "snapshot", a) == run(go, "snapshot", single)
    done("Go → MoonBit binary round trip → Go exact expanded snapshot")

    merged = temp / "merged.pb"
    merge_report = temp / "merge-report.json"
    data = report("merge", a, b, "--output", merged, "--verify", "--report", merge_report)
    assert json.loads(merge_report.read_text()) == data
    stats = data["statistics"]
    assert stats["verified"] and stats["output_committed"]
    assert stats["output"]["samples"] == 4 and stats["output"]["resources"] == 2
    assert stats["output"]["dictionary"]["function_table"] == 4
    assert stats["output"]["dictionary"]["attribute_table"] == 2
    assert stats["output"]["dictionary"]["link_table"] == 2
    assert stats["output"]["dictionary"]["mapping_table"] == 2
    assert [batch["output_resource_start"] for batch in stats["batches"]] == [0, 1]
    for batch, name in enumerate(("parse", "render")):
        inspected = report("inspect", merged, "--sample", f"{batch}/0/0/0")["statistics"]["sample"]
        assert inspected["sample"]["stack"]["locations"][0]["lines"][0]["function"]["name"] == name
        resource = {item["key"]: item["value"] for item in inspected["resource"]["resource"]["attributes"]}
        scope = {item["key"]: item["value"] for item in inspected["scope"]["scope"]["attributes"]}
        assert resource["service.name"]["string_value"] == f"svc-{name}"
        assert resource["nested"]["array_value"]["values"][0]["kvlist_value"]["values"][0]["value"]["string_value"] == name
        assert scope["scope.key"]["string_value"] == f"scope-{name}"
        assert scope["scope.bytes"]["bytes_value"] == "AID/XA=="
    done("merge remaps independent dictionaries, deduplicates common entries and keeps batch offsets")

    go_merged = temp / "go-merged.pb"
    run(go, "merge", go_merged, a, b)
    assert run(go, "snapshot", a, b) == run(go, "snapshot", go_merged) == run(go, "snapshot", merged)
    report("verify", a, b, "--candidate", go_merged)
    done("Collector MergeTo and MoonBit output agree after independent Go expansion")

    verify_report = temp / "verify-report.json"
    report("verify", a, b, "--candidate", merged, "--report", verify_report)
    assert json.loads(verify_report.read_text())["statistics"]["candidate"]["samples"] == 4
    correct = temp / "candidate-correct.json"
    report("merge", a, b, "--output", correct, "--verify")
    good = json.loads(correct.read_text())
    report("verify", a, b, "--candidate", correct)
    go_json = temp / "go.unknown"
    go_json.write_text(run(go, "dump", a))
    report("verify", a, "--candidate", go_json)
    report("validate", go_json, "--format", "json")
    json_binary = temp / "json-roundtrip.pb"
    report("merge", correct, "--output", json_binary, "--output-format", "pb", "--verify")
    assert run(go, "snapshot", merged) == run(go, "snapshot", json_binary)
    done("both formats, explicit/automatic format selection and standalone verify report")

    wrong_stack = copy.deepcopy(good)
    records(wrong_stack)[0]["stackIndex"] = records(good, 1)[0]["stackIndex"]
    path = write_json(temp / "wrong-stack.json", wrong_stack)
    report("validate", path)
    diff = report("verify", a, b, "--candidate", path, code=1)
    diagnostic = contains_code(diff, "semantic_mismatch", ".stack.locations[0].lines[0].function.name")
    assert diagnostic and (diagnostic["expected"], diagnostic["actual"]) == ("parse", "render")
    assert diagnostic["source"].startswith("input[0]") and diagnostic["candidate"].startswith("candidate.")
    done("in-range stack swap is structurally valid and fails semantic verification")

    changed = copy.deepcopy(good)
    attrs = changed["resourceProfiles"][1]["resource"]["attributes"]
    strings = changed["dictionary"]["stringTable"]
    service = next(item for item in attrs if strings[item["keyStrindex"]] == "service.name")
    service["keyStrindex"] = strings.index("app.go")
    wrong_resource = write_json(temp / "candidate-stale-resource.json", changed)
    for local in (correct, wrong_resource):
        stored = ROOT / "fixtures" / local.name
        if update:
            stored.write_bytes(local.read_bytes())
        assert json.loads(stored.read_text()) == json.loads(local.read_text()), f"refresh {stored.name}"
    report("validate", wrong_resource)
    result = report("verify", a, b, "--candidate", wrong_resource, code=1)
    assert contains_code(result, "semantic_mismatch", "resource_profiles[1].resource.attributes")
    done("historic resource-key rebinding positive and negative controls")

    fewer = copy.deepcopy(good)
    records(fewer).pop()
    path = write_json(temp / "missing.json", fewer)
    assert contains_code(report("verify", a, b, "--candidate", path, code=1), "missing_record", ".samples[1]")
    more = copy.deepcopy(good)
    records(more).append(copy.deepcopy(records(more)[0]))
    path = write_json(temp / "duplicate.json", more)
    assert contains_code(report("verify", a, b, "--candidate", path, code=1), "duplicate_record", ".samples[2]")
    records(more)[2]["values"][0] = "123"
    write_json(path, more)
    assert contains_code(report("verify", a, b, "--candidate", path, code=1), "added_record", ".samples[2]")
    distinct = copy.deepcopy(good)
    records(distinct)[1]["values"][0] = "8"
    path = write_json(temp / "distinct.json", distinct)
    both = report("verify", path, "--candidate", correct, code=1)
    assert contains_code(both, "duplicate_record", ".samples[1]")
    assert contains_code(both, "missing_record", ".samples[1]")
    done("missing, extra and duplicate sample occurrences are diagnosed individually")

    reordered = copy.deepcopy(good)
    dictionaries = reordered["dictionary"]
    # Preserve sentinel zero; swap the two non-sentinel stack rows and every ref.
    stacks = dictionaries["stackTable"]
    stacks[1], stacks[2] = stacks[2], stacks[1]
    for batch in range(2):
        for row in records(reordered, batch):
            row["stackIndex"] = 3 - row["stackIndex"]
        reordered["resourceProfiles"][batch]["resource"]["attributes"].reverse()
    reordered["resourceProfiles"].reverse()
    path = write_json(temp / "equivalent-reordered.json", reordered)
    report("verify", a, b, "--candidate", path)
    reordered["resourceProfiles"].append({"schemaUrl": "https://example.com/empty"})
    write_json(path, reordered)
    assert contains_code(report("verify", a, b, "--candidate", path, code=1), "added_record", ".resource_profiles[2]")
    report("verify", a, b, "--candidate", path, "--relaxed-groups")
    done("dictionary renumbering and transport reorder pass; strict mode sees empty groups")

    invalid = copy.deepcopy(good)
    records(invalid)[0]["stackIndex"] = -1
    records(invalid)[1]["attributeIndices"] = [1, 1]
    invalid["dictionary"]["functionTable"][0] = {"nameStrindex": 2}
    invalid["dictionary"]["locationTable"][1]["lines"][0]["functionIndex"] = 0
    invalid["resourceProfiles"][0]["resource"]["attributes"][0]["key"] = "inline"
    invalid["resourceProfiles"][1]["resource"]["entityRefs"] = [{"type": "service", "idKeys": ["missing"]}]
    profile(invalid)["originalPayloadFormat"] = "pprof"
    records(invalid)[0]["timestampsUnixNano"].append("2")
    path = write_json(temp / "invalid.json", invalid)
    diagnostics = report("validate", path, code=1)
    for code, fragment in (
        ("index_out_of_range", ".samples[0].stack_index"),
        ("duplicate_attribute_key", ".samples[1].attribute_indices[1]"),
        ("invalid_sentinel", ".function_table[0]"),
        ("required_reference", ".lines[0].function_index"),
        ("key_reference_conflict", ".resource.attributes[0]"),
        ("unknown_entity_key", ".entity_refs[0].id_keys[0]"),
        ("payload_pair_conflict", ".profiles[0]"),
        ("sample_length_conflict", ".samples[0]"),
    ):
        assert contains_code(diagnostics, code, fragment), diagnostics
    done("reference ranges, required zero, sentinels, duplicate keys and field conflicts")

    entities = copy.deepcopy(good)
    entities["resourceProfiles"][0]["resource"]["entityRefs"] = [
        {"type": "service", "schemaUrl": "https://example.com/entity",
         "idKeys": ["service.name"], "descriptionKeys": ["nested"]}
    ]
    profile(entities)["profileId"] = "AQIDBAUGBwgJCgsMDQ4PEA=="
    entity = write_json(temp / "entities.json", entities)
    entity_output = temp / "entity.pb"
    report("merge", entity, "--output", entity_output, "--verify")
    collector_entity = temp / "collector-entity.json"
    collector_entity.write_text(run(go, "dump", entity_output))
    assert "entityRefs" in collector_entity.read_text()
    report("verify", entity_output, "--candidate", collector_entity)
    done("entity references survive serialization and resolve resource attribute keys")

    truncated = temp / "truncated.pb"
    truncated.write_bytes(a.read_bytes()[:-1])
    assert contains_code(report("validate", truncated, code=1), "truncated_protobuf")
    unknown = temp / "unknown.pb"
    unknown.write_bytes(a.read_bytes() + b"\x78\x01")
    assert contains_code(report("validate", unknown, code=2), "unknown_field", "#15")
    unknown_json = write_json(temp / "unknown.json", {"notInSchema": 1})
    assert contains_code(report("validate", unknown_json, code=2), "unknown_field", "notInSchema")
    unknown_json.write_text('{"resourceProfiles":[],"resource_profiles":[]}')
    assert contains_code(report("validate", unknown_json, code=2), "duplicate_field")
    done("truncated wire input, unknown fields and duplicate JSON aliases")

    assert contains_code(report("validate", a, "--max-input-bytes", 1, code=1), "input_limit")
    assert contains_code(report("validate", b, "--max-dictionary-entries", 7, code=1), "dictionary_limit")
    capped = report("validate", path, "--max-diagnostics", 1, code=1)
    assert len(capped["diagnostics"]) == 1 and capped["omitted_diagnostics"] >= 1
    assert contains_code(report("validate", temp / "absent.pb", code=2), "file_io")
    assert contains_code(report("merge", a, "--output", temp / "absent" / "x.pb", code=2), "file_io")
    directory = temp / "directory.pb"
    directory.mkdir()
    assert contains_code(report("merge", a, "--output", directory, "--verify", code=2), "file_io")
    assert directory.is_dir()
    assert not list(temp.glob(".otelprof-*"))
    done("byte, dictionary and diagnostic limits plus missing/unwritable paths")

    sentinel = temp / "should-stay.pb"
    sentinel.write_bytes(b"existing target")
    limit = max(a.stat().st_size, b.stat().st_size)
    declined = report("merge", a, b, "--verify", "--output", sentinel, "--max-input-bytes", limit, code=1)
    assert contains_code(declined, "input_limit", "candidate")
    assert declined["statistics"]["output_committed"] is False
    assert sentinel.read_bytes() == b"existing target"
    no_destination = temp / "should-not-exist.pb"
    report("merge", a, b, "--verify", "--output", no_destination, "--max-input-bytes", limit, code=1)
    assert not no_destination.exists() and not list(temp.glob(".otelprof-*"))
    done("failed verification leaves the old destination intact and removes temporary files")

    for iteration in range(3):
        repeat = temp / f"repeat-{iteration}.pb"
        report("merge", a, b, "--output", repeat, "--verify")
        assert repeat.read_bytes() == merged.read_bytes()
    done("three repeated merges produce byte-identical protobuf")

    cpu = ROOT / "fixtures" / "cpu.pb"
    raw_cpu = ROOT / "fixtures" / "cpu.pprof"
    assert raw_cpu.read_bytes().startswith(b"\x1f\x8b")
    fresh_cpu, fresh_raw = temp / "cpu.pb", temp / "cpu.pprof"
    run(go, "capture", fresh_raw, fresh_cpu)
    for index, path in enumerate((cpu, fresh_cpu)):
        out = temp / f"cpu-{index}-roundtrip.pb"
        result = report("merge", path, "--output", out, "--verify")
        assert result["statistics"]["output"]["samples"] > 0
        assert run(go, "snapshot", path) == run(go, "snapshot", out)
        payload = profile(json.loads(run(go, "dump", out)))["originalPayload"]
        assert base64.b64decode(payload) == (raw_cpu if index == 0 else fresh_raw).read_bytes()
    done("stored and freshly generated Go runtime CPU pprof survive Go ↔ MoonBit")

    check_boundaries(report, temp, a, b)
    done("shared depth and size boundaries preserve valid, readable output")
    check_pairing(report, temp, good)
    done("stable Profile pairing preserves the verdict and attributes changes to the right ID")
    check_report_stages(cli, report, temp, a, b)
    done("machine-readable usage errors and report stages preserve merge commit semantics")

    check_wire_variants(cli, go, report, temp, a)
    done("packed, unpacked and mixed fields preserve order and match the Go oracle")
    check_budgets(report, temp, a, b, merged, wrong_resource)
    done("aggregate byte, sample and diagnostic budgets preserve output and verdicts")

    check_diff(cli, go, report, temp, a, b, good)
    done("diff verdicts, full counts, limits, formats, budgets and machine report")

    check_fingerprint_and_summary(cli, report, temp, a, b, good)
    done("fingerprint stdin parity, summary remainder accounting and diagnostic budget invariance")

    print(f"{count} acceptance groups passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--interop", type=Path, required=True)
    parser.add_argument("--update-fixtures", action="store_true")
    args = parser.parse_args()
    with TemporaryDirectory(prefix="otelprof-accept-") as temp:
        accept(args.cli.resolve(), args.interop.resolve(), Path(temp), args.update_fixtures)
