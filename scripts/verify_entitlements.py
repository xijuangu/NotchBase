"""读取已签名应用的权限。正式打包和离线回归共用同一检查。"""
from pathlib import Path
import plistlib
import subprocess
import sys

if len(sys.argv) != 2:
    raise SystemExit("请提供待检查的应用路径")

path = Path(__file__).resolve().parent.parent / "App/NotchBase.entitlements"
expected = plistlib.loads(path.read_bytes())
result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", Path(sys.argv[1]).resolve()],
                        check=True, capture_output=True)
if not result.stdout:
    raise SystemExit("未读取到签名权限")
actual = plistlib.loads(result.stdout)
if not all(actual.get(key) == value for key, value in expected.items()):
    raise SystemExit("签名权限缺失，请核对签名身份和权限清单")
