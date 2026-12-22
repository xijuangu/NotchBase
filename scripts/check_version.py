"""从源码核对公开构建使用的版本和标识。"""
import pathlib
import plistlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
license_text = (ROOT / "LICENSE").read_text(encoding="utf-8")
if not license_text.startswith("MIT License\n\nCopyright (c) 2026 xijuangu\n"):
    raise SystemExit("请核对 MIT 授权和署名")
if not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", version):
    raise SystemExit("VERSION 需填入三段版本号")
with (ROOT / "App/Info.plist").open("rb") as stream:
    info = plistlib.load(stream)
if info["CFBundleShortVersionString"] != version or info["CFBundleIdentifier"] != "dev.notchbase.app":
    raise SystemExit("请核对 macOS 标识与 VERSION")
source = (ROOT / "Sources/NotchBase/App/AppEnvironment.swift").read_text(encoding="utf-8")
if f'?? "{version}"' not in source:
    raise SystemExit("请同步 macOS 的备用版本号")
for location, key in [
    ("Sources/NotchBase/Modules/PluginPackage.swift", "currentHostVersion"),
    ("windows/Core/PluginFile.cs", "CurrentHostVersion"),
    ("SDK/build_plugin.sh", "CURRENT_HOST_VERSION"),
]:
    if f'{key} = "{version}"' not in (ROOT / location).read_text(encoding="utf-8"):
        raise SystemExit(f"请同步 {location} 的模块兼容版本")
print(f"NotchBase {version} · macOS build {info['CFBundleVersion']}")
