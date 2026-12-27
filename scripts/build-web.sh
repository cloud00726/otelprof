#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. scripts/env.sh
moon build --target js --release cmd/playground
out=_build/site
mkdir -p "$out"
cp web/index.html web/app.js web/worker.js web/style.css "$out/"
cp _build/js/release/build/cmd/playground/playground.js "$out/engine.js"
cp LICENSE "$out/"
touch "$out/.nojekyll"
python3 - "$out" <<'PY'
import base64,json,sys,re
from pathlib import Path
files={f:Path("fixtures",f).read_bytes() for f in ("a.pb","b.pb","cpu.pb","heap.pb","candidate-correct.json","candidate-stale-resource.json")}
doc=json.loads(files["candidate-correct.json"])
doc["dictionary"]["stringTable"].append("unused-demo-symbol")
files["orphan.json"]=json.dumps(doc,separators=(",",":")).encode()
version=re.search(r'^version = "([^"]+)"',Path("moon.mod").read_text(),re.M)[1]
Path(sys.argv[1],"fixtures.js").write_text('self.fixtures='+json.dumps({k:base64.b64encode(v).decode() for k,v in files.items()})+';')
page=Path(sys.argv[1],"index.html")
page.write_text(page.read_text().replace("__VERSION__",version))
PY
node tests/playground.cjs
