#!/usr/bin/env python3
"""从独立开发包创建和试用 macOS 原生模块。"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import uuid

KIT = Path(__file__).resolve().parent
TEMPLATE = dict(id="org.example.hydration", title="喝水计数", summary="记录喝水杯数，重启后继续",
                author="Example", version="1.0.0", type="HydrationModule")


def compiler_environment():
    # Swift 6.3.3 can exit before diagnostics with a non-ASCII temp path, including its fallbacks.
    # Only compiler processes need the system default. Keep the author's preview and output paths.
    env = os.environ.copy()
    for key in ("TMPDIR", "TMP", "TEMP"):
        if not env.get(key, "").isascii():
            del env[key]
    return env


def doctor():
    if sys.platform != "darwin" or platform.machine() != "arm64":
        raise ValueError("请在 Apple 芯片 Mac 上使用原生终端运行本工具。Windows 请运行 Module.ps1 doctor。")
    version = platform.mac_ver()[0]
    if int(version.split(".")[0]) < 14:
        raise ValueError("请使用 macOS 14 或更高版本。")
    print(f"macOS {version} · arm64 · Python {platform.python_version()}")

    def query(*args):
        command = ["xcrun", *args]
        try:
            return subprocess.run(command, check=True, text=True, capture_output=True,
                                  timeout=15, env=compiler_environment()).stdout.strip()
        except subprocess.CalledProcessError as error:
            reason = f"信号 {-error.returncode}" if error.returncode < 0 else f"退出状态 {error.returncode}"
            detail = f"{reason} {(error.stderr or error.stdout or '').strip()}".strip()
        except (OSError, subprocess.TimeoutExpired) as error:
            detail = str(error)
        raise ValueError(f"{' '.join(command)} 运行失败 · {detail}\n"
                         "请检查当前 Xcode 与 DEVELOPER_DIR。缺少命令行工具时可运行 xcode-select --install。")

    sdk = query("--sdk", "macosx", "--show-sdk-version")
    swift = re.search(r"\bSwift version ([0-9.]+)", query("swiftc", "--version"))
    query("--find", "nm")
    if not swift or int(swift[1].split(".")[0]) < 6:
        raise ValueError("请选用提供 Swift 6 的 Xcode 或命令行工具。")
    if not shutil.which("codesign"):
        raise ValueError("请检查 PATH 能否找到 macOS 自带的 /usr/bin/codesign。")
    print(f"Swift {swift[1]} · macOS SDK {sdk} · codesign")
    print("环境检查通过。可用 python3 module.py init ../Water 创建示例。")


def run_packer(info, *args):
    flags = [f"--{key}={info[key]}" for key in TEMPLATE]
    if "minimumHostVersion" in info:
        flags.append("--minimum-host-version=" + info["minimumHostVersion"])
        flags.extend("--capability=" + value for value in info.get("capabilities", []))
    run = subprocess.run(["/bin/bash", KIT / "build_plugin.sh", *flags, *args],
                         cwd=KIT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if run.returncode:
        if "SmallVector unable to grow" in run.stdout and "IRGenRequest" in run.stdout:
            print("Swift 生成代码时异常退出。若 Binding 使用方法引用，可试将 set: model.update "
                  "写成 set: { model.update($0) }。", file=sys.stderr)
        if "PluginFactory.swift:" in run.stdout:
            print(f"请检查 module.json 的 type（{info['type']}），应为项目中可用 () 创建的模块类型。", file=sys.stderr)
        sys.exit(run.stdout.strip() or "编译失败，请先运行 python3 module.py doctor。")


def create(folder, identity):
    if folder.is_symlink() or folder.exists() and (not folder.is_dir() or any(folder.iterdir())):
        raise ValueError("请选择新目录或空目录。")
    if identity:
        identifier, title, author = identity
        info = dict(id=identifier, title=title, summary="", author=author, version="1.0.0", type="StarterModule",
                    minimumHostVersion="2.5.0", capabilities=[])
        run_packer(info, "--validate-info")
        source = f'''import NotchBaseSDK
import SwiftUI

@MainActor
final class StarterModule: NotchModule {{
    let id = "{identifier}"
    let title = {json.dumps(title, ensure_ascii=False)}
    let icon = "square.grid.2x2"

    func makeExpandedView() -> AnyView {{
        AnyView(ModuleUI.status(title))
    }}
}}
'''
    else:
        info = TEMPLATE
        source = (KIT / "Examples/Hydration.swift").read_text(encoding="utf-8")
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "Module.swift").open("x", encoding="utf-8") as stream:
        stream.write(source)
    with (folder / "module.json").open("x", encoding="utf-8") as stream:
        json.dump(info, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(f"项目已创建 · {folder}")


def unique_fields(pairs):
    info = dict(pairs)
    if len(info) != len(pairs):
        raise ValueError("module.json 含有重复字段，请为每个字段保留一个值。")
    return info


def metadata(info):
    if not isinstance(info, dict):
        raise ValueError("请在 module.json 中填写一个模块对象。")
    required = TEMPLATE.keys()
    missing = required - info.keys()
    extra = info.keys() - required - {"minimumHostVersion", "capabilities", "sources"}
    if missing:
        raise ValueError("module.json 缺少字段 " + "、".join(sorted(missing)))
    if extra:
        raise ValueError("module.json 有多余字段 " + "、".join(sorted(extra)))
    for key, value in info.items():
        if key == "sources":
            if not isinstance(value, list) or not value or any(
                not isinstance(item, str) or not item.endswith(".swift") or item.startswith(".")
                or "/" in item or "\\" in item or "\0" in item for item in value
            ) or len({item.casefold() for item in value}) != len(value):
                raise ValueError("module.json 的 sources 请逐个列出同目录中的 Swift 文件名，每项填写一次。")
        elif key == "capabilities":
            if not isinstance(value, list) or not all(isinstance(name, str) and name for name in value):
                raise ValueError("module.json 的 capabilities 应为字符串数组。")
            if "minimumHostVersion" not in info:
                raise ValueError("请同时填写 module.json 的 minimumHostVersion 和 capabilities。")
        elif not isinstance(value, str) or (not value and key != "summary"):
            raise ValueError(f"请在 module.json 的 {key} 填写字符串。")
    return info


def build(folder, temp):
    manifest = folder / "module.json"
    if manifest.is_symlink() or not manifest.is_file():
        raise ValueError("项目目录需包含本地文件 module.json。")
    if manifest.stat().st_size > 8192:
        raise ValueError("module.json 超过 8 KiB，请精简模块信息。")
    info = metadata(json.loads(manifest.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_fields))
    # Reuse the distribution packer for metadata, type, link and signature checks.
    package = temp / "module.notchplugin"
    sources = [folder / name for name in info.get("sources", ["Module.swift"])]
    for source in sources:
        if source.is_symlink() or not source.is_file():
            raise ValueError(f"请检查项目中的本地文件 {source.name}。")
    run_packer(info, "--output", package, *(source.absolute() for source in sources))
    return info, package


def publish(folder, info, package):
    target = folder / f"{info['id']}-{info['version']}.notchplugin"
    checksum = target.with_suffix(".notchplugin.sha256")
    if any(f.is_symlink() or f.exists() and not f.is_file() for f in [target, checksum]):
        raise ValueError("请检查安装文件和校验文件的输出路径。")
    digest = hashlib.sha256(package.read_bytes()).hexdigest()
    staged = package.with_suffix(".sha256")
    staged.write_bytes(f"{digest}  {target.name}\n".encode("ascii"))
    os.replace(package, target)
    os.replace(staged, checksum)
    print(f"已打包 · {target} · Apple 芯片 · 本机临时签名\nSHA-256  {digest}")


def preview(command, package, actions, drop):
    temp = package.parent
    binary = temp / "module.dylib"
    manifest = json.loads(package.read_bytes())
    binary.write_bytes(base64.b64decode(manifest.pop("payload"), validate=True))
    compiler = ["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos14.0",
                "-parse-as-library", "-O", "-wmo"]
    sdk = temp / "NotchBaseSDK.o"
    # macOS may route UserDefaults through cfprefsd even with a separate home.
    # A fresh executable name also separates simultaneous previews.
    host = temp / ("NotchBasePreview-" + uuid.uuid4().hex)
    subprocess.run([*compiler, "-module-name", "NotchBaseSDK", "-emit-module",
                    "-emit-module-path", temp / "NotchBaseSDK.swiftmodule", "-emit-object", "-o", sdk,
                    *sorted((KIT / "Sources/NotchBaseSDK").glob("*.swift"))], cwd=KIT, env=compiler_environment(), check=True)
    # The archive carries the same queue and renderer as the app. In a checkout read them in place.
    tools = KIT / "Tools"
    shared = [tools / name for name in ("NoticeQueue.swift", "NoticePresentation.swift", "CompactNoticeView.swift",
                                        "DropPayload.swift")]
    if not shared[0].is_file() and (KIT.parent / "SDK/module.py").resolve() == Path(__file__).resolve():
        base = KIT.parent / "Sources/NotchBase"
        shared = [base / "Modules/NoticeQueue.swift", base / "Core/NoticePresentation.swift",
                  base / "UI/CompactNoticeView.swift", base / "Core/DropPayload.swift"]
    # Pass the object directly to ld. Older Swift drivers otherwise parse it as source under -wmo.
    subprocess.run([*compiler, "-I", temp, "-Xlinker", sdk, tools / "Preview.swift", *shared, "-o", host,
                    "-Xlinker", "-exported_symbol", "-Xlinker", "_$s12NotchBaseSDK*",
                    "-Xlinker", "-exported_symbol", "-Xlinker", "_$s*SwiftUI*12NotchBaseSDKE*"], cwd=KIT, env=compiler_environment(), check=True)
    home = temp / "profile"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    try:
        invocation = [host, command, binary, json.dumps(manifest, ensure_ascii=False), drop or "", *actions]
        subprocess.run(invocation, cwd=home, env=env, check=True,
                       timeout=30 if command == "test" else None)
    finally:
        subprocess.run(["/usr/bin/defaults", "delete", host.name],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if command == "dev" and not binary.with_suffix(".shown").is_file():
        sys.exit("预览提前结束，窗口尚未显示。请检查模块初始化和启用回调。")
    if command == "test" and not binary.with_suffix(".tested").is_file():
        sys.exit("模块测试提前结束，请检查启动和生命周期回调。")


def main():
    parser = argparse.ArgumentParser(
        allow_abbrev=False, description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""doctor 检查开发环境
init   创建喝水计数示例，或用 --id、--title 和 --author 创建自己的卡片
check  核对清单并编译，保留项目原有文件
dev    打开独立预览窗口，需加 --trust
test   运行标识、视图和启停检查，需加 --trust
pack   在项目目录生成 .notchplugin 和 .sha256""")
    parser.add_argument("command", choices=["doctor", "init", "check", "dev", "test", "pack"])
    parser.add_argument("folder", type=Path, nargs="?", help="模块项目目录")
    parser.add_argument("--trust", action="store_true", help="已核对源码并允许在独立进程运行模块")
    parser.add_argument("--id", help="反向域名，例如 org.example.notes")
    parser.add_argument("--title", help="卡片标题")
    parser.add_argument("--author", help="作者署名")
    parser.add_argument("--drop", choices=["files", "text"], help="在 test 执行操作前投放两份临时文件或两行示例文字")
    parser.add_argument("--action", action="append", default=[], help="在受信任的 test 里执行指定操作，可按顺序重复")
    args = parser.parse_args()
    if args.drop and args.command != "test":
        parser.error("--drop 仅用于 test。")
    if args.action and args.command != "test":
        parser.error("--action 仅用于 test。")
    identity = (args.id, args.title, args.author)
    custom = any(value is not None for value in identity)
    if custom and (args.command != "init" or not all(identity)):
        parser.error("请在 init 中同时提供 --id、--title 和 --author。")
    if args.command in ("dev", "test") and not args.trust:
        parser.error("原生代码可以使用当前用户的权限。请先审阅代码，再加 --trust 运行。")
    if args.trust and args.command not in ("dev", "test"):
        parser.error("--trust 仅用于 dev 和 test。")
    if args.command == "doctor":
        if args.folder is not None:
            parser.error("doctor 无需项目目录。")
        doctor()
        return
    if args.folder is None:
        parser.error("请提供项目目录。")
    if args.command == "init":
        create(args.folder, identity if custom else None)
        return
    if args.folder.is_symlink() or not args.folder.is_dir():
        parser.error("请选择已有的本地模块项目目录。")
    output = args.folder.absolute() if args.command == "pack" else None
    with tempfile.TemporaryDirectory(prefix=".notchbase-", dir=output) as stage:
        info, package = build(args.folder, Path(stage))
        if args.command == "pack":
            publish(args.folder, info, package)
        elif args.trust:
            preview(args.command, package, args.action, args.drop)
        else:
            print(f"编译检查通过 · {info['title']} {info['version']} · 未运行模块")


if __name__ == "__main__":
    try:
        main()
    except subprocess.TimeoutExpired:
        sys.exit("模块测试超过 30 秒，请检查初始化和界面回调。")
    except subprocess.CalledProcessError as error:
        sys.exit(f"预览进程或工具异常退出 · {error.returncode}")
    except json.JSONDecodeError as error:
        sys.exit(f"请检查 module.json 第 {error.lineno} 行、第 {error.colno} 列的格式。")
    except RecursionError:
        sys.exit("请检查 module.json 的嵌套层级。")
    except (ValueError, OSError) as error:
        sys.exit(str(error))
