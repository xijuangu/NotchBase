"""读取已签名应用的权限。正式打包和离线回归共用同一检查。"""
import argparse
from pathlib import Path
import plistlib
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--developer-id", action="store_true", help="额外检查正式签名和时间戳")
parser.add_argument("bundle", type=Path)
args = parser.parse_args()

path = Path(__file__).resolve().parent.parent / "App/NotchBase.entitlements"
expected = plistlib.loads(path.read_bytes())
signature = subprocess.run(["codesign", "-dv", "--verbose=4", args.bundle.resolve()],
                           check=True, capture_output=True).stderr
# CodeDirectory 中的 CS_RUNTIME 标志也适用于无证书的本地回归。
flags = re.search(rb"^CodeDirectory .*flags=0x([0-9a-fA-F]+)", signature, re.M)
if not flags or not int(flags[1], 16) & 0x10000:
    raise SystemExit("未启用强化运行时")
if args.developer_id:
    if not re.search(rb"^Authority=Developer ID Application: .+", signature, re.M):
        raise SystemExit("缺少 Developer ID Application 正式签名")
    if not re.search(rb"^Timestamp=.+", signature, re.M):
        raise SystemExit("正式签名缺少安全时间戳")
result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", args.bundle.resolve()],
                        check=True, capture_output=True)
if not result.stdout:
    raise SystemExit("未读取到签名权限")
actual = plistlib.loads(result.stdout)
if actual != expected:
    raise SystemExit("签名权限与应用声明不一致，请核对缺失或额外的权限")
