#!/usr/bin/env python3
"""从独立开发包创建和试用 macOS 原生模块。"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

KIT = Path(__file__).resolve().parent
TEMPLATE = dict(id="org.example.hydration", title="喝水计数", summary="记录喝水杯数，重启后继续",
                author="Example", version="1.0.0", type="HydrationModule")


def create(folder):
    if folder.is_symlink() or folder.exists() and (not folder.is_dir() or any(folder.iterdir())):
        raise ValueError("请选择新目录或空目录。")
    folder.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(KIT / "Examples/Hydration.swift", folder / "Module.swift")
    with (folder / "module.json").open("x", encoding="utf-8") as stream:
        json.dump(TEMPLATE, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(f"项目已创建 · {folder}")


def metadata(pairs):
    info = dict(pairs)
    if len(info) != len(pairs):
        raise ValueError("module.json 含有重复字段，请为每个字段保留一个值。")
    required = TEMPLATE.keys()
    missing = required - info.keys()
    extra = info.keys() - required - {"minimumHostVersion", "capabilities"}
    if missing:
        raise ValueError("module.json 缺少字段 " + "、".join(sorted(missing)))
    if extra:
        raise ValueError("module.json 有多余字段 " + "、".join(sorted(extra)))
    for key, value in pairs:
        if key == "capabilities":
            if not isinstance(value, list) or not all(isinstance(name, str) and name for name in value):
                raise ValueError("module.json 的 capabilities 应为字符串数组。")
            if "minimumHostVersion" not in info:
                raise ValueError("请同时填写 module.json 的 minimumHostVersion 和 capabilities。")
        elif not isinstance(value, str) or (not value and key != "summary"):
            raise ValueError(f"请在 module.json 的 {key} 填写字符串。")
    return info


def build(folder, temp):
    manifest = folder / "module.json"
    source = folder / "Module.swift"
    if any(f.is_symlink() or not f.is_file() for f in [manifest, source]):
        raise ValueError("项目目录需包含本地文件 module.json 和 Module.swift。")
    if manifest.stat().st_size > 8192:
        raise ValueError("module.json 超过 8 KiB，请精简模块信息。")
    info = json.loads(manifest.read_text(encoding="utf-8-sig"), object_pairs_hook=metadata)
    if not isinstance(info, dict):
        raise ValueError("请在 module.json 中填写一个模块对象。")
    # Reuse the distribution packer for metadata, type, link and signature checks.
    package = temp / "module.notchplugin"
    flags = [f"--{key}={info[key]}" for key in TEMPLATE]
    if "minimumHostVersion" in info:
        flags.append("--minimum-host-version=" + info["minimumHostVersion"])
        flags.extend("--capability=" + value for value in info.get("capabilities", []))
    run = subprocess.run(["/bin/bash", KIT / "build_plugin.sh", *flags, "--output", package,
                          source.absolute()], cwd=KIT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if run.returncode:
        sys.exit(run.stdout.strip() or "编译失败，请检查 Swift 工具链。")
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


def preview(command, info, package):
    temp = package.parent
    binary = temp / "module.dylib"
    binary.write_bytes(base64.b64decode(json.loads(package.read_bytes())["payload"], validate=True))
    compiler = ["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos14.0",
                "-parse-as-library", "-O", "-wmo"]
    sdk = temp / "NotchBaseSDK.o"
    # macOS may route UserDefaults through cfprefsd even with a separate home.
    # A fresh executable name also separates simultaneous previews.
    host = temp / ("NotchBasePreview-" + uuid.uuid4().hex)
    subprocess.run([*compiler, "-module-name", "NotchBaseSDK", "-emit-module",
                    "-emit-module-path", temp / "NotchBaseSDK.swiftmodule", "-emit-object", "-o", sdk,
                    *sorted((KIT / "Sources/NotchBaseSDK").glob("*.swift"))], cwd=KIT, check=True)
    subprocess.run([*compiler, "-I", temp, sdk, KIT / "Tools/Preview.swift", "-o", host,
                    "-Xlinker", "-exported_symbol", "-Xlinker", "_$s12NotchBaseSDK*"], cwd=KIT, check=True)
    home = temp / "profile"
    home.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    try:
        invocation = [host, command, binary, info["id"], info["title"]]
        if "minimumHostVersion" in info:
            invocation.append(",".join(info.get("capabilities", [])))
        subprocess.run(invocation, cwd=home, env=env, check=True,
                       timeout=30 if command == "test" else None)
    finally:
        subprocess.run(["/usr/bin/defaults", "delete", host.name],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if command == "test" and not binary.with_suffix(".tested").is_file():
        sys.exit("模块测试提前结束，请检查启动和生命周期回调。")


def main():
    parser = argparse.ArgumentParser(
        allow_abbrev=False, description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""init   在新目录或空目录创建喝水计数项目
check  核对清单并编译，保留项目原有文件
dev    打开独立预览窗口，需加 --trust
test   运行标识、视图和启停检查，需加 --trust
pack   在项目目录生成 .notchplugin 和 .sha256""")
    parser.add_argument("command", choices=["init", "check", "dev", "test", "pack"])
    parser.add_argument("folder", type=Path, help="模块项目目录")
    parser.add_argument("--trust", action="store_true", help="已核对源码并允许在独立进程运行模块")
    args = parser.parse_args()
    if args.command in ("dev", "test") and not args.trust:
        parser.error("原生代码可以使用当前用户的权限。请先审阅代码，再加 --trust 运行。")
    if args.trust and args.command not in ("dev", "test"):
        parser.error("--trust 仅用于 dev 和 test。")
    if args.command == "init":
        create(args.folder)
        return
    if args.folder.is_symlink() or not args.folder.is_dir():
        parser.error("请选择已有的本地模块项目目录。")
    output = args.folder.absolute() if args.command == "pack" else None
    with tempfile.TemporaryDirectory(prefix=".notchbase-", dir=output) as stage:
        info, package = build(args.folder, Path(stage))
        if args.command == "pack":
            publish(args.folder, info, package)
        elif args.trust:
            preview(args.command, info, package)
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
