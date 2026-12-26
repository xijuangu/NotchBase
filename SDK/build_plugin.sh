#!/bin/bash
# 在 SDK 目录运行 ./build_plugin.sh --example，即可得到 Counter.notchplugin。
set -euo pipefail
exec python3 - "$(cd "$(dirname "$0")" && pwd)" "$@" <<'PY'
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unicodedata

CURRENT_HOST_VERSION = "2.10.0"
CAPABILITY_PROTOCOLS = {
    "actions": "ModuleActionProviding",
    "fileDrop": "FileDropReceiving",
    "textDrop": "TextDropReceiving",
    "compactNotices": "CompactNoticeProviding",
    "moduleLayout": "ModuleLayoutProviding",
}
MODERN_FEATURES = {"compactNotices", "moduleLayout"}
sdk = Path(sys.argv[1])
p = argparse.ArgumentParser(prog="build_plugin.sh", description="将使用 NotchBase SDK 的 Swift 类打包成 macOS 原生模块。")
p.add_argument("--validate-info", action="store_true", help="只核对项目清单，供创建项目时使用")
p.add_argument("--example", action="store_true", help="打包 SDK 的随手计数示例")
p.add_argument("--type", help="实现 NotchModule 且可使用 () 初始化的 Swift 类名")
p.add_argument("--id", help="稳定的反向域名，与模块 id 一致")
p.add_argument("--title", help="模块名称，与模块 title 一致")
p.add_argument("--author", help="作者署名")
p.add_argument("--version", help="例如 1.0.0")
p.add_argument("--summary", help="模块简介，与模块 summary 一致")
p.add_argument("--minimum-host-version", help="模块要求的 NotchBase 最低版本，从 2.5.0 开始")
p.add_argument("--capability", action="append", default=[], help="每项填写一个功能名，可重复传入此参数")
p.add_argument("--output", "-o", type=Path, help="生成的 .notchplugin 文件路径")
p.add_argument("sources", nargs="*", type=Path, help="组成模块的一个或多个 Swift 源文件")
args = p.parse_args(sys.argv[2:])
if args.example:
    if args.sources or any((args.type, args.id, args.title, args.author, args.version, args.summary)):
        p.error("--example 可与 --output 一起使用。")
    args.type, args.id, args.title = "CounterModule", "org.example.counter", "随手计数"
    args.author, args.version, args.summary = "NotchBase", "1.0.0", "点击计数，在模块设置里调整步长"
    args.sources = [sdk / "Examples/Counter.swift"]
    args.output = args.output or Path("Counter.notchplugin")

if not all((args.type, args.id, args.title, args.author, args.version, args.sources or args.validate_info)):
    p.error("请提供 --type、--id、--title、--author、--version 和 Swift 文件，或使用 --example。")
if not all(part.isidentifier() for part in args.type.split(".")):
    p.error("请填写 Swift 类名。")
labels = args.id.split(".")
if (len(args.id) > 80 or len(labels) < 2 or labels[0] == "shared" or
        any(not re.fullmatch(r"[a-z][a-z0-9-]{0,62}", part) or part.endswith("-")
            or part.startswith("xn--") for part in labels)):
    p.error("请用小写反向域名作为标识，例如 org.example.counter。")
def numbers(version, field):
    if not re.fullmatch(r"(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}", version) or any(
            int(n) > 65535 for n in version.split(".")):
        p.error(f"{field} 请用 x.y.z，每段在 0 到 65535 之间。")
    return tuple(map(int, version.split(".")))

numbers(args.version, "version")
if args.minimum_host_version is not None:
    minimum = numbers(args.minimum_host_version, "minimumHostVersion")
    if minimum < (2, 5, 0):
        p.error("minimumHostVersion 从 2.5.0 开始。兼容早期应用的模块可沿用原来的六个字段。")
    if minimum > numbers(CURRENT_HOST_VERSION, "NotchBase"):
        p.error(f"minimumHostVersion 为 {args.minimum_host_version}，请使用对应版本的开发包。")
    if len(set(args.capability)) != len(args.capability) or not set(args.capability) <= CAPABILITY_PROTOCOLS.keys():
        p.error("capabilities 支持 actions、fileDrop、textDrop、compactNotices 和 moduleLayout，每项填写一次。")
    if minimum < (2, 6, 0) and not set(args.capability).isdisjoint(MODERN_FEATURES):
        p.error("紧凑通知和自适应布局需要 minimumHostVersion 为 2.6.0 或更高版本。")
elif args.capability:
    p.error("声明 capabilities 时请提供 --minimum-host-version。")
for label, value, limit in [("名称", args.title, 40), ("作者", args.author, 60), ("简介", args.summary or "", 160)]:
    if len(value) > limit or value != value.strip() or re.search(
            r"[\u034f\u115f\u1160\u17b4\u17b5\u180b-\u180f\u3164\ufe00-\ufe0f\uffa0\U000e0000-\U000e0fff]", value
    ) or any(
            unicodedata.category(c)[0] == "C" or unicodedata.category(c) in {"Zl", "Zp"} for c in value):
        p.error(f"{label}最多 {limit} 个字符，请检查首尾空格和隐藏字符。")

if args.validate_info:
    sys.exit(0)

output = args.output or Path(f"{args.id}-{args.version}.notchplugin")
if output.suffix != ".notchplugin" or output.is_symlink() or (output.exists() and not output.is_file()):
    p.error("请选择扩展名为 .notchplugin 的普通文件路径。")
sources = [path.resolve() for path in args.sources]
if any(not path.is_file() or path.suffix != ".swift" for path in sources):
    p.error("请检查 Swift 源文件路径。")

metadata = dict(format=1, platform="macos-arm64", id=args.id, title=args.title, author=args.author,
                version=args.version, summary=args.summary or "")
if args.minimum_host_version is not None:
    metadata.update(format=2, minimumHostVersion=args.minimum_host_version, capabilities=args.capability)
digest = hashlib.sha256(json.dumps(metadata, sort_keys=True).encode())
digest.update(args.type.encode())
for file in sources:
    digest.update(hashlib.sha256(file.read_bytes()).digest())
name = "NotchPlugin_" + digest.hexdigest()[:24]
target = ["-target", "arm64-apple-macos14.0"]
compiler = ["xcrun", "swiftc", *target, "-swift-version", "6", "-parse-as-library", "-O", "-wmo"]

def capability_check(capability, protocol):
    # Swift selects the more specific overload for conforming entry types, including
    # inherited and extension conformances. The private function is never called.
    if args.minimum_host_version is None and capability not in MODERN_FEATURES:
        return ""
    declared = capability in args.capability
    present, absent = ("Match", "Mismatch") if declared else ("Mismatch", "Match")
    correction = "删除" if declared else "添加"
    return f"""
@MainActor private func verify_{capability}(_ entry: {args.type}.Type) {{
    struct Match {{ func verify() {{}} }}
    struct Mismatch {{
        @available(*, unavailable, message: "请在 module.json 的 capabilities 中{correction} {capability}。")
        func verify() {{}}
    }}
    func probe<T>(_: T.Type) -> {absent} {{ {absent}() }}
    func probe<T: NotchBaseSDK.{protocol}>(_: T.Type) -> {present} {{ {present}() }}
    let result = probe(entry)
    result.verify()
}}
"""

def report_mismatch(diagnostics):
    # Swift already rejected this build. Use only the generated diagnostics for a copyable correction.
    mismatches = set(re.findall(r"PluginFactory\.swift:\d+:\d+: error: .*?module\.json 的 capabilities 中(?:添加|删除) (\w+)。",
                                diagnostics))
    if not mismatches:
        return
    actual = set(args.capability) ^ mismatches
    changed = [name for name in CAPABILITY_PROTOCOLS if name in mismatches]
    if args.minimum_host_version is None:
        sys.exit("请在 module.json 填写 minimumHostVersion 2.6.0 或更高版本，并在 capabilities 中声明使用的功能，包括 "
                 + "、".join(changed) + "。")
    expected = json.dumps([name for name in CAPABILITY_PROTOCOLS if name in actual])
    version = "请将 minimumHostVersion 设为 2.6.0 或更高版本。" if minimum < (2, 6, 0) and actual & MODERN_FEATURES else ""
    sys.exit(f"请核对 module.json 的 capabilities（{'、'.join(changed)}），按实现改为 {expected}。{version}")

def build(folder):
    # The Swift driver can abort with a non-ASCII TMPDIR. Keep the staging folder chosen above.
    for key in ("TMPDIR", "TMP", "TEMP"):
        if not os.environ.get(key, "").isascii():
            del os.environ[key]
    entry = folder / "PluginFactory.swift"
    entry.write_text("""import NotchBaseSDK
@MainActor @_cdecl("NotchBasePluginCreateV1")
public func createNotchBaseModule() -> UnsafeMutableRawPointer? {
    let module: any NotchModule = """ + args.type + """()
    return Unmanaged.passRetained(module as AnyObject).toOpaque()
}
""" + "".join(capability_check(key, protocol) for key, protocol in CAPABILITY_PROTOCOLS.items()), encoding="utf-8")
    # 只编译 SDK 的类型声明，运行时绑定宿主的实现和同一份协议元数据。
    module = folder / "NotchBaseSDK.swiftmodule"
    obj = folder / "Module.o"
    binary = folder / (name + ".dylib")
    subprocess.run([*compiler, "-emit-module", "-module-name", "NotchBaseSDK", "-emit-module-path", module,
                    *sorted((sdk / "Sources/NotchBaseSDK").glob("*.swift"))], check=True)
    compiled = subprocess.run([*compiler, "-I", folder, "-module-name", name, "-emit-object", "-o", obj,
                               entry, *sources], stderr=subprocess.PIPE, text=True)
    if compiled.returncode:
        report_mismatch(compiled.stderr)
    sys.stderr.write(compiled.stderr)
    compiled.check_returncode()
    symbols = subprocess.check_output(["xcrun", "nm", "-uj", obj], text=True).splitlines()
    imports = []
    # SwiftUI 扩展的符号先写被扩展的类型，再写定义扩展的 SDK。
    current_apis = ("AdaptiveCardModule", "CompactSummary", "CardPageRows", "CardPageControls",
                    "PreferenceGroup", "PreferenceToggle", "PreferenceRow", "IconButton", "NotchButton",
                    "IslandPressStyle", "IslandMotion", "MotionKind", "ModuleWithTemporaryWork",
                    "PageExitObserving", "ShelfRestoring", "ShelfSnapshot", "FileDragHandle", "FileDragSourceView")
    for symbol in symbols:
        extension = re.match(r"^_\$s[0-9]+SwiftUI.*12NotchBaseSDKE", symbol)
        if extension or symbol.startswith("_$s12NotchBaseSDK"):
            if (extension or any(api in symbol for api in current_apis)) and (
                    not args.minimum_host_version or minimum < (2, 10, 0)):
                p.error("使用新版卡片控件、拖出或工作保护接口时，请将 minimumHostVersion 设为 2.10.0 或更高版本。")
            if "ModuleSettingsHost" in symbol and (not args.minimum_host_version or minimum < (2, 9, 0)):
                p.error("从卡片打开模块设置需要 minimumHostVersion 为 2.9.0 或更高版本。")
            if any(token in symbol for token in ("CompactNoticeDelivery", "NoticeKind", "inferredKind")):
                if not args.minimum_host_version or minimum < (2, 9, 0):
                    p.error("区分结果与进度需要 minimumHostVersion 为 2.9.0 或更高版本。")
            imports.extend(["-Xlinker", "-U", "-Xlinker", symbol])
    if not imports:
        p.error("请检查模块是否实现了 NotchBase SDK 的 NotchModule 协议。")
    subprocess.run(["xcrun", "swiftc", *target, "-emit-library", obj, "-o", binary,
                    "-Xlinker", "-exported_symbol", "-Xlinker", "_NotchBasePluginCreateV1",
                    "-Xlinker", "-install_name", "-Xlinker", "@rpath/" + binary.name, *imports], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", binary], check=True)
    subprocess.run(["codesign", "--verify", "--strict", binary], check=True)
    if binary.stat().st_size > 8 * 1024 * 1024:
        p.error("模块二进制最大 8 MiB。")
    payload = binary.read_bytes()
    metadata.update(sha256=hashlib.sha256(payload).hexdigest(), payload=base64.b64encode(payload).decode("ascii"))
    (folder / "package").write_text(json.dumps(metadata, ensure_ascii=False, separators=(",", ":")) + "\n",
                                    encoding="utf-8")
    os.replace(folder / "package", output)

try:
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".notchplugin-", dir=output.absolute().parent) as folder:
        build(Path(folder))
except subprocess.CalledProcessError as error:
    if error.returncode < 0:
        sys.exit(f"{' '.join(error.cmd[:2])} 收到信号 {-error.returncode}，请运行 python3 module.py doctor 检查工具链。")
    sys.exit(error.returncode)
except OSError as error:
    sys.exit(str(error))
print(f"已生成 {output} · Apple 芯片 · 本机临时签名")
PY
