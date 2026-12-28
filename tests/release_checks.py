#!/usr/bin/env python3
"""Compact the full reference graph and mutate every field in the pinned schema."""
if not __debug__:
    raise SystemExit("Python assertions required: disable -O, -OO and PYTHONOPTIMIZE")

import argparse
import base64
import copy
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from .acceptance import ROOT, contains_code, run, write_json
from scripts.schema import SCALARS, camel_name, load_schema


def full_request():
    strings = [""]
    indices = {}

    def intern(value):
        if value not in indices:
            indices[value] = len(strings)
            strings.append(value)
        return indices[value]

    # The dead stack only reaches dead rows. Live indices change in every table.
    orphan = intern("orphan")
    key = intern("sample.kind")
    unit = intern("count")
    name = intern("worker")
    filename = intern("worker.go")
    system_name = intern("worker.impl")
    cpu = intern("cpu")
    nano = intern("nanoseconds")
    indexed = intern("indexed-value")
    resource_index = intern("resource.indexed")
    dictionary = {
        "stringTable": strings,
        "attributeTable": [{}, {"keyStrindex": orphan, "value": {"boolValue": True}},
                           {"keyStrindex": key, "value": {"intValue": "6"}, "unitStrindex": unit}],
        "mappingTable": [{}, {"filenameStrindex": orphan, "attributeIndices": [1]},
                         {"filenameStrindex": filename, "memoryStart": "4000", "memoryLimit": "9000",
                          "fileOffset": "3", "attributeIndices": [2]}],
        "functionTable": [{}, {"nameStrindex": orphan},
                          {"nameStrindex": name, "systemNameStrindex": system_name,
                           "filenameStrindex": filename, "startLine": "12"}],
        "linkTable": [{},
                      {"traceId": "AQAAAAAAAAAAAAAAAAAAAA==", "spanId": "AQAAAAAAAAA="},
                      {"traceId": "AgAAAAAAAAAAAAAAAAAAAA==", "spanId": "AgAAAAAAAAA="}],
        "locationTable": [{},
                          {"mappingIndex": 1, "lines": [{"functionIndex": 1}], "attributeIndices": [1]},
                          {"mappingIndex": 2, "address": "4201",
                           "lines": [{"functionIndex": 2, "line": "17", "column": "23"}],
                           "attributeIndices": [2]}],
        "stackTable": [{}, {"locationIndices": [1]}, {"locationIndices": [2, 2]}],
    }
    sample = {"stackIndex": 2, "attributeIndices": [2], "linkIndex": 2,
              "values": ["13", "10"], "timestampsUnixNano": ["21", "22"]}
    profile = {
        "sampleType": {"typeStrindex": cpu, "unitStrindex": nano},
        "samples": [sample, copy.deepcopy(sample)],
        "timeUnixNano": "20", "durationNano": "10",
        "periodType": {"typeStrindex": cpu, "unitStrindex": nano}, "period": "2",
        "profileId": "AwAAAAAAAAAAAAAAAAAAAA==", "droppedAttributesCount": 3,
        "originalPayloadFormat": "pprof", "originalPayload": "AAECAw==",
        "attributeIndices": [2],
    }
    array = [
        {"stringValue": "inline"}, {"boolValue": True}, {"intValue": "-55"}, {"doubleValue": -0.5},
        {"stringValueStrindex": indexed}, {"bytesValue": "eHk="},
        {"kvlistValue": {"values": [{"key": "nested", "value": {"stringValue": "label"}}]}},
    ]
    match = {
        "resource": {
            "attributes": [
                {"keyStrindex": resource_index, "value": {"stringValueStrindex": indexed}},
                {"key": "resource.literal", "value": {"arrayValue": {"values": array}}},
            ],
            "droppedAttributesCount": 2,
            "entityRefs": [{"schemaUrl": "https://example.org/entity", "type": "example",
                            "idKeys": ["resource.indexed"], "descriptionKeys": ["resource.literal"]}],
        },
        "scopeProfiles": [
            {},
            {"scope": {"name": "example", "version": "v1", "droppedAttributesCount": 4,
                       "attributes": [{"key": "scope", "value": {"stringValueStrindex": indexed}}]},
             "profiles": [profile], "schemaUrl": "https://example.org/scope"},
        ],
        "schemaUrl": "https://example.org/resource",
    }
    return {"dictionary": dictionary, "resourceProfiles": [{}, match]}


def assert_mutations(cli, report, temp, req):
    schema = load_schema(ROOT / "third_party/opentelemetry-proto")
    sites = {}

    def crawl(kind, value, path):
        for repeated, typ, snake, _ in schema[kind]:
            field = camel_name(snake)
            if field not in value:
                continue
            target = typ.split(".")[-1]
            field_path = (*path, field)
            sites.setdefault((kind, snake), (field_path, bool(repeated), target))
            if target in schema:
                if repeated:
                    indices = range(len(value[field]))
                    if kind == "ProfilesDictionary":
                        indices = reversed(indices)  # Prefer the reachable, nonzero row.
                    for n in indices:
                        crawl(target, value[field][n], (*field_path, n))
                else:
                    crawl(target, value[field], field_path)

    crawl("ExportProfilesServiceRequest", req, ())
    expected = {(message, snake) for message, fields in schema.items() for _, _, snake, _ in fields}
    assert set(sites) == expected, sorted(expected - set(sites))
    source = write_json(temp / "full.json", req)
    report("validate", source)
    counts = {"structural": 0, "semantic": 0}
    for name, (path, repeated, target) in sites.items():
        candidate = copy.deepcopy(req)
        parent = candidate
        for part in path[:-1]:
            parent = parent[part]
        field = path[-1]
        previous = parent[field]
        if repeated or target in schema:
            del parent[field]
        elif name[1].endswith("_index") or name[1].endswith("_strindex"):
            # Zero is a distinct semantic value or a required-reference failure.
            parent[field] = previous + 1 if name == ("KeyValue", "key_strindex") else 0
        elif target == "bool":
            parent[field] = not previous
        elif target == "bytes":
            data = base64.b64decode(previous)
            parent[field] = base64.b64encode(bytes([data[0] ^ 16]) + data[1:]).decode()
        elif target == "string":
            parent[field] = previous + "-changed"
        elif target == "double":
            parent[field] = previous * 2
        else:
            assert target in SCALARS
            parent[field] = str(int(previous) + 1) if isinstance(previous, str) else previous + 1
        changed = write_json(temp / "field-mutation.json", candidate)
        validation = subprocess.run([cli, "validate", changed, "--json"], capture_output=True, text=True)
        assert validation.returncode in (0, 1), (name, validation.stdout, validation.stderr)
        try:
            outcome = report("verify", source, "--candidate", changed, code=1)
            assert any(d["severity"] == "error" for d in outcome["diagnostics"])
            if validation.returncode == 0:
                wire = temp / "field-mutation.pb"
                report("merge", changed, "--output", wire, "--verify")
                assert any(d["severity"] == "error"
                           for d in report("verify", source, "--candidate", wire, code=1)["diagnostics"])
                counts["semantic"] += 1
            else:
                counts["structural"] += 1
        except AssertionError as error:
            raise AssertionError(f"{name[0]}.{name[1]}: {error}") from error
    return counts


def assert_compact(go, report, temp, req):
    j = write_json(temp / "compact-source.json", req)
    pb = temp / "compact-source.pb"
    report("merge", j, "--output", pb, "--verify")
    original_go = run(go, "snapshot", pb)
    outputs = {}
    for source, ext in ((j, "json"), (pb, "pb")):
        output = temp / f"compact-result.{ext}"
        result = report("compact", source, "--output", output)
        statistics = result["statistics"]
        assert all(count == 1 for count in statistics["dictionary_removed"].values()), statistics
        assert len(statistics["dictionary_removed"]) == 7
        assert int(statistics["input_bytes"]) == source.stat().st_size
        assert int(statistics["output_bytes"]) == output.stat().st_size
        assert int(statistics["saved_bytes"]) == source.stat().st_size - output.stat().st_size > 0
        assert statistics["output"]["samples"] == statistics["output"]["scopes"] == 2
        assert statistics["output"]["resources"] == 2
        assert result["stages"] == {"verification": "passed", "output": "committed", "report": "not_requested"}
        report("verify", source, "--candidate", output)
        repeated = temp / f"compact-repeat.{ext}"
        again = report("compact", output, "--output", repeated)
        assert all(x == 0 for x in again["statistics"]["dictionary_removed"].values())
        assert output.read_bytes() == repeated.read_bytes()
        outputs[ext] = output
    assert run(go, "snapshot", outputs["pb"]) == original_go
    groups = json.loads(outputs["json"].read_text())["resourceProfiles"]
    assert groups[0] == {} and groups[1]["scopeProfiles"][0] == {}
    samples = groups[1]["scopeProfiles"][1]["profiles"][0]["samples"]
    assert len(samples) == 2 and samples[0] == samples[1]
    report("verify", outputs["json"], "--candidate", outputs["pb"])

    empty = write_json(temp / "empty.json", {})
    report("compact", empty, "--output", temp / "empty.pb")
    broken = copy.deepcopy(req)
    broken["dictionary"]["stackTable"][2]["locationIndices"] = [999]
    broken_path = write_json(temp / "compact-broken.json", broken)
    saved = outputs["pb"].read_bytes()
    failure = report("compact", broken_path, "--output", outputs["pb"], code=1)
    assert contains_code(failure, "index_out_of_range")
    assert outputs["pb"].read_bytes() == saved and not list(temp.glob(".otelprof-*"))
    return pb.stat().st_size, outputs["pb"].stat().st_size


def assert_heap(go, report, temp):
    recorded = ROOT / "fixtures/heap.pb"
    recorded_raw = ROOT / "fixtures/heap.pprof"
    raw, wire = temp / "heap.pprof", temp / "heap.pb"
    run(go, "capture-heap", raw, wire)
    for i, (pprof, original) in enumerate(((recorded_raw, recorded), (raw, wire))):
        output = temp / f"heap-compacted-{i}.pb"
        result = report("compact", original, "--output", output)
        assert result["statistics"]["output"]["samples"] > 0
        assert run(go, "snapshot", original) == run(go, "snapshot", output)
        if i == 0:
            assert result["statistics"]["saved_bytes"] == "0"
            assert original.read_bytes() == output.read_bytes()
        go_json = json.loads(run(go, "dump", output))
        observed = go_json["resourceProfiles"][0]["scopeProfiles"][0]["profiles"][0]
        assert base64.b64decode(observed["originalPayload"]) == pprof.read_bytes()
        assert go_json["dictionary"]["stringTable"][observed["sampleType"]["typeStrindex"]] == "inuse_space"


def main(cli, go, temp):
    def report(*args, code=0):
        data = json.loads(run(cli, *args, "--json", code=code))
        if data.get("report_version") != 1 or data.get("exit_code") != code:
            raise AssertionError(f"unexpected report version or status for {args}")
        return data

    base = full_request()
    before, after = assert_compact(go, report, temp, base)
    print(f"PASS compact removes transitive orphans across seven tables ({before} -> {after} protobuf bytes)")
    assert_heap(go, report, temp)
    print("PASS retained and freshly sampled Go heap profiles round trip with original payload bytes")
    result = assert_mutations(cli, report, temp, base)
    print(f"PASS {sum(result.values())} schema field mutations: "
          f"{result['semantic']} detected by semantics in both formats, {result['structural']} rejected structurally")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--interop", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="otelprof-release-") as temp:
        main(args.cli.resolve(), args.interop.resolve(), Path(temp))
