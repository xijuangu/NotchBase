"""只检查本地 ad hoc 包。正式签名包由 package_release.sh --notarize 在签名后验证。"""
import hashlib
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

if len(sys.argv) != 1:
    raise SystemExit("本脚本不接受参数，仅检查 ad hoc 包")

root = Path(__file__).resolve().parent.parent
app = root / "build/NotchBase.app"
local = root / "build/local/NotchBase.app"
info = plistlib.loads((root / "App/Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
machine = subprocess.check_output(["lipo", "-archs", app / "Contents/MacOS/NotchBase"], text=True).strip()
name = f"NotchBase-v{version}-macOS-{machine}-adhoc"
zip_path = root / "build/release" / (name + ".zip")


def require(test, reason):
    if not test:
        raise SystemExit(reason)


def validate(bundle, expected=True):
    check = subprocess.run(["python3", root / "scripts/build_manifest.py", "--verify", bundle],
                           capture_output=True, text=True)
    require((check.returncode == 0) == expected, check.stderr or "缺陷样本通过了检查")
    return check.stderr


validate(app)
subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
signature = subprocess.run(["codesign", "-dv", "--verbose=2", app], check=True, capture_output=True, text=True)
require("Signature=adhoc" in signature.stderr.splitlines(), "必须提供临时签名的标准版")
if local.exists() and (local / "Contents/Info.plist").exists():
    require("个人构建" in validate(local, False), "个人版隔离失败")

checksum = hashlib.sha256(zip_path.read_bytes()).hexdigest()
require(Path(str(zip_path) + ".sha256").read_text() == f"{checksum}  {zip_path.name}\n", "校验文件不匹配")
with zipfile.ZipFile(zip_path) as archive:
    require(archive.testzip() is None, "ZIP 损坏")
    names = archive.namelist()
    require(len(names) == len(set(names)), "ZIP 条目重复")
    expected = {f"{name}/{app.name}/{p.relative_to(app)}": p for p in app.rglob("*") if p.is_file()}
    for license_file in ("LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.txt"):
        expected[name + "/" + license_file] = root / license_file
    for example in ("WorldClock", "Markdown", "NotchBase"):
        path = f"SharedCards/{example}.notchmodule"
        expected[f"{name}/{path}"] = root / "Examples" / path
    for item in archive.infolist():
        require(not stat.S_ISLNK(item.external_attr >> 16), "ZIP 含符号链接")
    require({i.filename for i in archive.infolist() if not i.is_dir()} == set(expected), "ZIP 文件清单不匹配")
    for path, source in expected.items():
        require(archive.read(path) == source.read_bytes(), "ZIP 文件内容不匹配 " + path)
    for path in names:
        require(path.startswith(name + "/") and ".." not in Path(path).parts, "非法归档路径")
        require("LocalModules" not in path and ".DS_Store" not in path, "归档含本地文件")
    require(archive.read(name + "/NotchBase.app/Contents/Info.plist") ==
            (root / "App/Info.plist").read_bytes(), "压缩包版本不正确")
    binary = archive.read(name + "/NotchBase.app/Contents/MacOS/NotchBase")
    require(binary == (app / "Contents/MacOS/NotchBase").read_bytes(), "压缩包二进制不匹配")
    require(all(s in binary for s in [b"SystemMonitorModule", b"FileShelfModule", b"ModuleRuntime"]),
            "缺少基础模块或宿主")
    for module in ("QuickAccess", "TextShelf", "FocusTimer", "Calendar", "AIQuota"):
        require((module + "Module").encode() in binary, "缺少可选模块 " + module)
    require(all(token in binary for token in [b"SharedCardModule", b"ModuleLibrary", b"NotchBasePluginCreateV1"]),
            "缺少共享卡片或原生模块导入")
    exported = subprocess.check_output(["xcrun", "nm", "-gUj", app / "Contents/MacOS/NotchBase"])
    sdk = subprocess.check_output(["xcrun", "swift-demangle"], input=exported).decode()
    for protocol in ("NotchModule", "ModuleHost", "HostedModule", "ConfigurableModule",
                     "FileDropReceiving", "TextDropReceiving", "ModuleActionProviding"):
        require(f"protocol descriptor for NotchBaseSDK.{protocol}" in sdk, "缺少 SDK 协议导出 " + protocol)
    for item in ("ModuleSettingsStore.load", "ModuleSettingsStore.save", "ModuleAction.init"):
        require(f"NotchBaseSDK.{item}(" in sdk, "缺少 SDK 接口导出 " + item)
    for identifier, suffix in (("dev.notchbase.shared-card", "notchmodule"),
                               ("dev.notchbase.native-plugin", "notchplugin")):
        require(any(d["LSItemContentTypes"] == [identifier] for d in info["CFBundleDocumentTypes"])
                and any(d["UTTypeIdentifier"] == identifier and
                        d["UTTypeTagSpecification"]["public.filename-extension"] == [suffix]
                        for d in info["UTExportedTypeDeclarations"]), "模块文件类型声明不匹配 " + suffix)
    require(not any(symbol in binary for symbol in [b"TerminalModule", b"SwiftTerm", b"MusicModule",
                                                    b"BatteryModule", b"InputSourceModule"]), "含有已下架或个人模块")
    require("NSAppleEventsUsageDescription" not in info and "NSCalendarsFullAccessUsageDescription" in info,
            "应用权限说明与随附模块不一致")
    require(plistlib.loads((root / "App/NotchBase.entitlements").read_bytes()) ==
            {"com.apple.security.personal-information.calendars": True}, "强化运行时权限不正确")
    require(b"LocalModules" not in binary and b"NotchBaseLocalBuild" not in binary, "含有个人构建代码")


with tempfile.TemporaryDirectory(dir=root / "build") as scratch:
    copy = Path(scratch) / app.name
    shutil.copytree(app, copy)
    validate(copy)
    # 仅在临时副本上验证强化运行时的权限回读，无证书、网络或公证操作。
    check_entitlements = ["python3", root / "scripts/verify_entitlements.py", copy]
    subprocess.run(["codesign", "--force", "--options", "runtime", "--timestamp=none",
                    "--entitlements", root / "App/NotchBase.entitlements", "--sign", "-", copy],
                   check=True, capture_output=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", copy], check=True)
    subprocess.run(check_entitlements, check=True)
    official = subprocess.run([*check_entitlements, "--developer-id"], capture_output=True, text=True)
    require(official.returncode != 0 and "Developer ID Application" in official.stderr, "误接受了临时签名")
    # 在副本上替换为错误的权限，不能因运行时已启用而漏过声明差异。
    partial = Path(scratch) / "partial.entitlements"
    partial.write_bytes(plistlib.dumps({"com.apple.security.automation.apple-events": True}))
    subprocess.run(["codesign", "--force", "--options", "runtime", "--timestamp=none",
                    "--entitlements", partial, "--sign", "-", copy], check=True, capture_output=True)
    incomplete = subprocess.run(check_entitlements, capture_output=True, text=True)
    require(incomplete.returncode != 0 and "权限与应用声明不一致" in incomplete.stderr, "未拦截不匹配的权限")
    plist = copy / "Contents/Info.plist"
    plist.write_bytes(plistlib.dumps(dict(info, NotchBaseLocalBuild=True)))
    require("个人构建" in validate(copy, False), "未拦截个人标识")
    shutil.copy2(app / "Contents/Info.plist", plist)
    (copy / "Contents/Resources/Source.sha256").write_text("0" * 64)
    require("源码与构建不一致" in validate(copy, False), "未拦截过期构建")
print(f"发布检查通过 · {version} {machine} · 临时签名、强化运行时、正式身份误用、权限回读、完整清单、个人标记、输入一致性、许可和 SHA-256")
