"""Check the unmodified, publicly reproducible SDK fixtures before executing them."""
import base64
import hashlib
import json
from pathlib import Path

FROZEN = (
    ("Counter", "2.2.2", "macOS", "227c94b75634db5b6461854da4e126a83d8171298d9add26c40d526073556962"),
    ("Counter", "2.2.2", "Windows", "2d0d0ccc09b62b841c4c9b5e0262726b67f0e9d59ac20380250906f2d9a258fa"),
    ("Transfer", "2.6.0", "Windows", "f7ae069b37088ab47ac1e9566b059fd865d8ce9c45d744e99c28d67933986bd2"),
)

for example, version, name, sha in FROZEN:
    platform = {"macOS": "macos-arm64", "Windows": "windows-x64"}[name]
    path = Path(__file__).with_name(f"{example}-{version.replace('.', '')}-{name}.notchplugin")
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        raise SystemExit(f"{name} · original v{version} SDK fixture missing or changed")
    data = json.loads(path.read_bytes())
    dll = base64.b64decode(data["payload"], validate=True)
    if (data["id"] != f"org.example.{example.lower()}" or data["version"] != "1.0.0" or
            data["platform"] != platform or hashlib.sha256(dll).hexdigest() != data["sha256"]):
        raise SystemExit(f"{name} · unexpected example identity or contents")
    print(f"PASS v{version} {platform} · {sha}")
