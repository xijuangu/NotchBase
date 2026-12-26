"""Compare actual Mach-O imports from independent modules with the standard app's SDK exports."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from build_manifest import ROOT, manifest


def api(lines):
    # SwiftUI extensions encode the extended type before the name of the SDK.
    return {s for s in lines if s.startswith("_$s12NotchBaseSDK") or "12NotchBaseSDKE" in s}


def symbols(flags, file):
    raw = subprocess.check_output(["xcrun", "nm", flags, file], text=True)
    return api(raw.splitlines())


def main(files):
    app = ROOT / "build/NotchBase.app/Contents"
    source = app / "Resources/Source.sha256"
    if not source.is_file() or source.read_text().strip() != manifest():
        message = "请先运行 ./scripts/build_app.sh 构建同一份源码的标准版。"
        if os.environ.get("CI") == "true":
            raise SystemExit(message)
        print("已跳过标准版导出检查。" + message)
        return
    exports = {"NotchBase": symbols("-gUj", app / "MacOS/NotchBase")}
    swiftpm = ROOT / "build/swiftpm-exports.txt"
    if os.environ.get("CI") == "true" and swiftpm.exists():
        exports["SwiftPM"] = api(line.split()[-1] for line in swiftpm.read_text().splitlines() if line.strip())
    with tempfile.TemporaryDirectory() as folder:
        image = Path(folder) / "probe.dylib"
        for file in files:
            image.write_bytes(base64.b64decode(json.loads(file.read_bytes())["payload"], validate=True))
            imports = symbols("-uj", image)
            for host, public in exports.items():
                if not imports or not imports <= public:
                    raise SystemExit(f"{host} · {file.name} · SDK symbols missing {sorted(imports - public)}")
            print(f"PASS {file.stem} · {len(imports)} SDK symbols · {', '.join(exports)}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("请提供独立模块文件。")
    main([Path(arg) for arg in sys.argv[1:]])
