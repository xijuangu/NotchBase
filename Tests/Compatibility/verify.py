"""Check the unmodified, publicly reproducible v2.2.2 plugin fixtures before executing them."""
import base64
import hashlib
import json
from pathlib import Path

FROZEN = {
    "macOS": ("macos-arm64", "227c94b75634db5b6461854da4e126a83d8171298d9add26c40d526073556962"),
    "Windows": ("windows-x64", "2d0d0ccc09b62b841c4c9b5e0262726b67f0e9d59ac20380250906f2d9a258fa"),
}

for name, (platform, sha) in FROZEN.items():
    path = Path(__file__).with_name(f"Counter-222-{name}.notchplugin")
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        raise SystemExit(f"{name} · original v2.2.2 SDK fixture missing or changed")
    data = json.loads(path.read_bytes())
    dll = base64.b64decode(data["payload"], validate=True)
    if (data["id"] != "org.example.counter" or data["version"] != "1.0.0" or
            data["platform"] != platform or hashlib.sha256(dll).hexdigest() != data["sha256"]):
        raise SystemExit(f"{name} · unexpected example identity or contents")
    print(f"PASS v2.2.2 {platform} · {sha}")
