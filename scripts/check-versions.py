"""Guard active review references. Historical benchmark versions stay intact."""
from pathlib import Path
import re

def read(path):
    return Path(path).read_text(encoding="utf8")

manifest = read("moon.mod")
version = re.search(r'^version = "([^"]+)"', manifest, re.M)[1]
module = re.search(r'^name = "([^"]+)"', manifest, re.M)[1]
sdk = re.search(r'MOONBIT_INSTALL_VERSION: (\S+)', read(".github/workflows/check.yml"))[1]
checks = {
    "cmd/main/options.mbt": [f'cli_version : String = "{version}"'],
    "examples/consumer/moon.mod": [f'"{module}@{version}"'],
    "examples/consumer/moon.pkg": [f'"{module}/src"'],
    "cmd/main/moon.pkg": [f'"{module}/src"'],
    "README.md": [f"{module}@{version}", f"releases/tag/v{version}", "docs/assets/demo.gif"],
    "docs/compatibility.md": [sdk],
    "docs/development/environment.md": [sdk],
    "docs/contest/项目申报书.md": [f"评审版本** {version}", f"releases/tag/v{version}"],
}
for file, expected in checks.items():
    for text in expected:
        if text not in read(file):
            raise SystemExit(f"{file} missing {text}")
for file in ("docs/contest/项目申报书.md","docs/acceptance.md"):
    if re.findall(r"git clone --branch (\S+)", read(file))[:1] != ["v"+version]:
        raise SystemExit(f"{file}: stale review checkout")
if not Path("docs/assets/demo.gif").read_bytes().startswith(b"GIF8"):
    raise SystemExit("missing demo")
print(f"Review version verified: {module}@{version}, moonc {sdk}")
