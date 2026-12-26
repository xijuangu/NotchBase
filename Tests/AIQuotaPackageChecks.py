"""Verify the independent AI quota downloads without loading their code."""
import base64
import hashlib
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
identity = json.loads((root / "windows/Modules/AIQuota/module.json").read_text(encoding="utf-8"))
targets = {
    "macOS-arm64": ("2.6.0", ["actions", "compactNotices", "moduleLayout"]),
    "Windows-x64": ("2.9.0", ["compactNotices", "moduleLayout"]),
}


def check(target):
    minimum, capabilities = targets[target]
    path = root / "build/release" / f"NotchBase-AIQuota-v{identity['version']}-{target}.notchplugin"
    content = path.read_bytes()
    checksum = hashlib.sha256(content).hexdigest()
    if Path(str(path) + ".sha256").read_text(encoding="ascii").strip() != f"{checksum}  {path.name}":
        raise SystemExit(f"Invalid SHA-256 file for {path.name}")
    package = json.loads(content)
    payload = base64.b64decode(package.pop("payload"), validate=True)
    expected = {k: identity[k] for k in ("id", "title", "author", "version", "summary")}
    expected.update(format=2, platform=target.lower(), capabilities=capabilities,
                    minimumHostVersion=minimum, sha256=hashlib.sha256(payload).hexdigest())
    if package != expected or not payload or b"/Users/" in payload or b"\\Users\\" in payload:
        raise SystemExit(f"Check package identity, binary hash and source paths in {path.name}")
    print(f"PASS {path.name} · {checksum}")


for platform in sys.argv[1:] or targets:
    check(platform)
