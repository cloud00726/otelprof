#!/bin/sh
set -eu
python3 -c 'if not __debug__: raise SystemExit("Python assertions required: disable -O, -OO and PYTHONOPTIMIZE")'
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if test "$#" -gt 0; then
  case "$1" in
    /*) cli=$1 ;;
    *) cli="$PWD/$1" ;;
  esac
else
  moon -C "$root" build --target native --release
  cli="$root/_build/native/release/build/cmd/main/main.exe"
fi
cd "$root"
work=$(mktemp -d /tmp/otelprof-demo.XXXXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM

"$cli" inspect fixtures/a.pb --sample 0/0/0/0 --json > "$work/inspect.json"
"$cli" merge fixtures/a.pb fixtures/b.pb --output "$work/merged.pb" --verify \
  --report "$work/merge.json" > "$work/merge.txt"
"$cli" verify fixtures/a.pb fixtures/b.pb --candidate "$work/merged.pb" \
  --report "$work/verify.json" > "$work/verify.txt"

valid_status=0
"$cli" validate fixtures/candidate-stale-resource.json > "$work/valid.txt" || valid_status=$?
test "$valid_status" -eq 0
invalid_status=0
"$cli" verify fixtures/a.pb fixtures/b.pb --candidate fixtures/candidate-stale-resource.json \
  --json > "$work/stale.json" 2> "$work/stale.txt" || invalid_status=$?
test "$invalid_status" -eq 1

python3 - "$work/with-orphan.json" <<'PY'
import json, sys
from pathlib import Path

request = json.loads(Path("fixtures/candidate-correct.json").read_text())
request["dictionary"]["stringTable"].append("unused-demo-symbol")
Path(sys.argv[1]).write_text(json.dumps(request, separators=(",", ":")) + "\n")
PY

"$cli" compact "$work/with-orphan.json" --output "$work/compacted.json" \
  --report "$work/compact.json" > "$work/compact.txt"
python3 - "$work" <<'PY'
import json, sys
from pathlib import Path

root = Path(sys.argv[1])
merge = json.loads((root / "merge.json").read_text())
verify = json.loads((root / "verify.json").read_text())
stale = json.loads((root / "stale.json").read_text())
compact = json.loads((root / "compact.json").read_text())
inspect = json.loads((root / "inspect.json").read_text())
assert inspect["statistics"]["sample"]["sample"]["stack"]["locations"][0]["lines"][0]["function"]["name"] == "parse"
assert merge["stages"]["verification"] == "passed"
assert merge["statistics"]["output"]["samples"] == 4
assert verify["exit_code"] == 0
wrong_key = next(d for d in stale["diagnostics"] if d["code"] == "semantic_mismatch")
assert wrong_key["path"] == "candidate.resource_profiles[1].resource.attributes[0].key"
assert (wrong_key["expected"], wrong_key["actual"]) == ("service.name", "app.go")
assert compact["stages"]["verification"] == "passed"
assert compact["statistics"]["dictionary_removed"]["string_table"] == 1
assert compact["statistics"]["saved_bytes"] == "21"
print("inspect   首帧为 parse")
print(f"merge     {merge['statistics']['output']['samples']} 条样本，回读核验通过")
print("verify    正确候选返回 0，错绑候选结构合法但核验返回 1")
print(f"          {wrong_key['path']}  {wrong_key['expected']} → {wrong_key['actual']}")
print(f"compact   删除 1 条孤立字符串，净节省 {compact['statistics']['saved_bytes']} 字节")
PY
