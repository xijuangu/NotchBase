#!/usr/bin/env python3
"""校验发布输入。只记录标准源码的摘要，不收录目录、开发机信息或个人配置。"""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parent.parent
INFO = ROOT / "App/Info.plist"


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def manifest():
    inputs = [INFO, ROOT / "Package.swift", ROOT / "App/NotchBase.icns",
              ROOT / "VERSION", ROOT / "LICENSE", ROOT / "NOTICE", ROOT / "THIRD_PARTY_NOTICES.txt",
              ROOT / "scripts/build_app.sh", ROOT / "scripts/local_cards.py",
              ROOT / "App/NotchBase.entitlements", ROOT / "scripts/build_manifest.py"]
    for folder in ("Sources/NotchBase", "SDK/Sources/NotchBaseSDK"):
        inputs.extend((ROOT / folder).rglob("*.swift"))
    digest = hashlib.sha256()
    for item in sorted(inputs):
        check(item.resolve() == item, "标准版的构建输入不能来自符号链接")
        digest.update(item.relative_to(ROOT).as_posix().encode() + b"\0")
        digest.update(hashlib.sha256(item.read_bytes()).digest())
    return digest.hexdigest()


def verify(app):
    check(app.is_dir() and not app.is_symlink(), "找不到标准应用")
    contents = app / "Contents"
    resources = contents / "Resources"
    check((contents / "Info.plist").read_bytes() == INFO.read_bytes(), "拒绝个人构建或版本不匹配的应用")
    info = plistlib.loads(INFO.read_bytes())
    version = info["CFBundleShortVersionString"]
    check(re.fullmatch(r"\d+\.\d+\.\d+", version) and info["CFBundleVersion"].isdigit(), "请核对版本号")
    check(info.get("CFBundleIdentifier") == "dev.notchbase.app" and not info.get("NotchBaseLocalBuild"),
          "应用标识或构建类型不正确")
    expected = {"Source.sha256", "LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.txt",
                "NotchBase.icns", "DynamicNotchKit-LICENSE.txt"}
    check({item.name for item in resources.iterdir()} == expected, "应用资源清单不匹配")
    check((resources / "Source.sha256").read_text().strip() == manifest(), "源码与构建不一致，请重新构建")
    for name in ("LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.txt"):
        check((resources / name).read_bytes() == (ROOT / name).read_bytes(), "请核对许可文件 " + name)
    check((resources / "NotchBase.icns").read_bytes() == (ROOT / "App/NotchBase.icns").read_bytes(), "图标不一致")
    license_text = (resources / "DynamicNotchKit-LICENSE.txt").read_bytes()
    check(license_text and (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes().endswith(license_text),
          "第三方许可不一致")
    for file in app.rglob("*"):
        check(not file.is_symlink() and file.name != "LocalModules", "应用中含有不应分发的路径")
    print("标准版构建输入及许可检查通过 · " + version)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", type=Path)
    args = parser.parse_args()
    if args.verify:
        verify(args.verify)
    else:
        print(manifest())
