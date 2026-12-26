"""用独立开发包构建随附模块，保留原有应用和发布文件。"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
MAC_QUOTA = "Sources/NotchBase/AIQuota"
WIN_QUOTA = "windows/NotchBase/AIQuota"
QUOTA_MANIFEST = "windows/Modules/AIQuota/module.json"
BUNDLED = {
    "macos": [MAC_QUOTA, *(f"Sources/NotchBase/{name}" for name in (
        "SystemMonitor", "FileShelf", "TextShelf", "FocusTimer", "QuickAccess", "Calendar"))],
    "windows": [WIN_QUOTA, *(f"windows/NotchBase/{name}" for name in (
        "SystemMonitor", "FocusTimer", "QuickAccess"))],
}


def configure_dotnet():
    if not shutil.which("dotnet") and (ROOT / ".deps/dotnet/dotnet").is_file():
        os.environ["PATH"] = str((ROOT / ".deps/dotnet").resolve()) + os.pathsep + os.environ["PATH"]
        if (ROOT / ".deps/nuget").is_dir():
            os.environ.setdefault("NUGET_PACKAGES", str((ROOT / ".deps/nuget").resolve()))


def copy(source, target):
    if source.is_symlink() or not source.is_file():
        raise SystemExit(f"请检查模块源文件 {source}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy(source, target)


def copy_sources(source, target, pattern):
    for path in sorted(source.rglob(pattern)):
        relative = path.relative_to(source)
        if any(part in {"bin", "obj", ".build"} for part in relative.parts):
            continue
        # Swift requires unique basenames and the Mac release script reads a flat source folder.
        output = target / (path.name if path.suffix == ".swift" else relative)
        if output.exists():
            raise SystemExit(f"重复的模块源文件名 {path.name}")
        copy(path, output)


def build_windows(kit, source, manifest, target):
    # Keep the public packer's Core files in a separate executable. The card
    # sees only the platform libraries and the SDK assembly from the archive.
    windows = kit / "Windows"
    project = windows / "Module"
    project.mkdir()
    copy_sources(source, project, "*.cs")
    (project / "Module.csproj").write_text("""<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWPF>true</UseWPF>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <DebugType>none</DebugType>
  </PropertyGroup>
  <ItemGroup><ProjectReference Include="../SDK/NotchBase.SDK.csproj" /></ItemGroup>
</Project>""")
    pack = windows / "Pack"
    pack.mkdir()
    (pack / "Pack.csproj").write_text("""<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><OutputType>Exe</OutputType></PropertyGroup>
  <ItemGroup>
    <Compile Include="../SDK/Pack/Program.cs" />
    <Compile Include="../Core/CardFile.cs;../Core/LocalPaths.cs;../Core/PluginFile.cs;../Core/PluginMetadata.cs" />
  </ItemGroup>
</Project>""")
    config = kit / "NuGet.Config"
    config.write_text("<configuration><packageSources><clear/></packageSources></configuration>")
    for folder in (project, pack):
        subprocess.run(["dotnet", "build", "-c", "Release", "--nologo", "--configfile", config,
                        "--disable-build-servers", "--verbosity", "quiet"], cwd=folder, check=True)
    subprocess.run(["dotnet", pack / "bin/Release/net10.0/Pack.dll",
                    project / "bin/Release/net10.0-windows/Module.dll", manifest, target], cwd=kit, check=True)


def build_project(kit, stage, platform, source):
    manifest = stage / "module.json"
    copy(source / "module.json", manifest)
    info = json.loads(manifest.read_bytes())
    target = stage / "module.notchplugin"
    if "sources" in info:
        # The build inside NotchBase and the author project must compile the same files.
        suffix = "*.swift" if platform == "macos" else "*.cs"
        paths = [p.relative_to(source).as_posix() for p in source.rglob(suffix)
                 if not {"bin", "obj", ".build"}.intersection(p.relative_to(source).parts)]
        if sorted(info["sources"]) != sorted(paths):
            raise SystemExit(f"{source.name} 的 sources 与随附版编译的源码不同。")
        if platform == "macos" or sys.platform == "win32":
            copy_sources(source, stage, suffix)
            tool = ([sys.executable, kit / "macOS/module.py"] if platform == "macos" else
                    ["pwsh", "-NoProfile", "-File", kit / "Windows/Module.ps1"])
            subprocess.run([*tool, "pack", stage], cwd=stage, check=True)
            target, = stage.glob("*.notchplugin")
            return target
    if platform == "macos":
        flags = [f"--{key}={info[key]}" for key in ("id", "title", "summary", "type", "author", "version")]
        if "minimumHostVersion" in info:
            flags.append("--minimum-host-version=" + info["minimumHostVersion"])
        flags.extend("--capability=" + item for item in info.get("capabilities", []))
        copy_sources(source, stage, "*.swift")
        subprocess.run(["bash", kit / "macOS/build_plugin.sh", *flags, "--output", target,
                        *sorted(stage.glob("*.swift"))], cwd=stage, check=True)
    else:
        build_windows(kit, source, manifest, target)
    return target


def build_quota(kit, stage, platform):
    # The Mac release script supplies the multi-file build flags and takes the
    # independent module version from the Windows manifest.
    for path in (QUOTA_MANIFEST, "Tests/AIQuotaPackageChecks.py"):
        copy(ROOT / path, stage / path)
    manifest = stage / QUOTA_MANIFEST
    info = json.loads(manifest.read_bytes())
    if platform == "macos":
        target = "macOS-arm64"
        copy(ROOT / "scripts/package_ai_quota.sh", stage / "scripts/package_ai_quota.sh")
        copy_sources(ROOT / MAC_QUOTA, stage / MAC_QUOTA, "*.swift")
        (kit / "macOS/build_plugin.sh").chmod(0o755)
        subprocess.run(["bash", "scripts/package_ai_quota.sh", kit / "macOS"], cwd=stage, check=True)
    else:
        target = "Windows-x64"
        output = stage / "build/release" / f"NotchBase-AIQuota-v{info['version']}-{target}.notchplugin"
        output.parent.mkdir(parents=True)
        build_windows(kit, ROOT / WIN_QUOTA, manifest, output)
        checksum = hashlib.sha256(output.read_bytes()).hexdigest()
        output.with_suffix(".notchplugin.sha256").write_text(f"{checksum}  {output.name}\n")
    subprocess.run([sys.executable, "Tests/AIQuotaPackageChecks.py", target], cwd=stage, check=True)
    output, = (stage / "build/release").glob("*.notchplugin")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=BUNDLED)
    parser.add_argument("--project", type=Path, help="单独检查含 module.json 和模块源码的目录")
    parser.add_argument("--archive", type=Path, help="使用可信的同版本 Module Kit ZIP，旁边需有 .sha256 文件")
    parser.add_argument("--output-dir", type=Path, help="保留独立包及校验值，用于标准版安装演练")
    args = parser.parse_args()
    if args.platform == "windows":
        configure_dotnet()
    if args.archive:
        archive = args.archive.resolve()
    else:
        version = (ROOT / "VERSION").read_text().strip()
        archive = ROOT / "build/checks" / f"NotchBase-v{version}-ModuleKit.zip"
        subprocess.run([sys.executable, "scripts/package_module_kit.py", "--check"], cwd=ROOT, check=True)
    subprocess.run([sys.executable, "Tests/ModuleKitChecks.py", archive], cwd=ROOT, check=True)
    os.environ.setdefault("CLANG_MODULE_CACHE_PATH", str(ROOT / "build/checks/clang-cache"))
    sources = [args.project.resolve()] if args.project else [ROOT / path for path in BUNDLED[args.platform]]
    for source in sources:
        with tempfile.TemporaryDirectory(prefix="NotchBase-build-") as folder:
            stage = Path(folder)
            with ZipFile(archive) as kit:
                kit.extractall(stage)
            if source == ROOT / (MAC_QUOTA if args.platform == "macos" else WIN_QUOTA):
                package = build_quota(stage / archive.stem, stage, args.platform)
            else:
                package = build_project(stage / archive.stem, stage, args.platform, source)
            data = package.read_bytes()
            info = json.loads(data)
            if args.output_dir:
                # Only trusted, packer-validated output contributes the filename.
                out = args.output_dir.resolve()
                out.mkdir(parents=True, exist_ok=True)
                filename = f"{info['id']}-{info['version']}.notchplugin"
                target = out / filename
                sidecar = out / (filename + ".sha256")
                if target.parent != out or target.is_symlink() or sidecar.is_symlink():
                    raise SystemExit("请检查独立包的输出目录。")
                target.write_bytes(data)
                sidecar.write_bytes(f"{hashlib.sha256(data).hexdigest()}  {filename}\n".encode("ascii"))
            print(f"PASS {info['id']} · {args.platform}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.returncode)
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise SystemExit(f"请检查工具链、项目清单与源码文件。{error}")
