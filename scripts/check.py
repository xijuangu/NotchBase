"""Run fast, non-interactive checks from the repository root."""
import argparse
from pathlib import Path
import subprocess
import sys

from ci_scope import BOTH, changed_paths, jobs, select
from check_bundled_modules import BUNDLED, configure_dotnet


def run(*cmd):
    print("+", *cmd, flush=True)
    if not args.plan:
        subprocess.run(cmd, check=True)


def check():
    paths = changed_paths(args.base, local=True)
    tasks = {args.platform} if args.platform else select(paths)

    # A mixed change may include SDK documentation alongside unrelated application code.
    sources = {path for path in paths if jobs(path) & BOTH}

    def touches(*prefixes):
        return any(path.startswith(prefixes) for path in sources)

    def check_bundled(platform, *inputs):
        if touches("scripts/check_bundled_modules.py", "Tests/BundledModuleChecks.py"):
            run(sys.executable, "Tests/BundledModuleChecks.py", platform)
        elif touches("scripts/package_module_kit.py", *inputs, *(path + "/" for path in BUNDLED[platform])):
            run(sys.executable, "scripts/check_bundled_modules.py", platform)

    if not args.platform:
        run("git", "diff", "--check", args.base, "--", ".", ":(exclude)*.md")
        run(sys.executable, "scripts/check_version.py")
        run(sys.executable, "scripts/check_docs.py")
        if "ci" in tasks:
            run(sys.executable, "Tests/CIScopeChecks.py")
        if "kit" in tasks:
            version = Path("VERSION").read_text().strip()
            run(sys.executable, "scripts/package_module_kit.py", "--check")
            run(sys.executable, "Tests/ModuleKitChecks.py", f"build/checks/NotchBase-v{version}-ModuleKit.zip")

    if "macos" in tasks:
        if args.plan or sys.platform == "darwin":
            run("./scripts/build_app.sh", "--check")
            run("./scripts/test.sh", "--core")
            if touches("SDK/", "Examples/SelectionCard/", "Tests/SDK", "Tests/NativePlugin", "Tests/Transfer",
                       "Tests/ModuleLayout", "scripts/test_sdk", "Sources/NotchBase/Modules/"):
                run("./scripts/test_sdk.sh")
            if touches("Sources/NotchBase/Extras/", "Sources/NotchBase/BuiltIn/", "Tests/Extra",
                       "scripts/test_extras", *(path + "/" for path in BUNDLED["macos"])):
                run("./scripts/test_extras.sh")
            if touches("Sources/NotchBase/AIQuota/", "Tests/AIQuota", "Tests/Contracts/ai-quota", "scripts/test_ai_quota"):
                run("./scripts/test_ai_quota.sh")
            check_bundled("macos", "SDK/Sources/", "SDK/build_plugin.sh", "scripts/package_ai_quota.sh")
        elif args.platform:
            raise SystemExit("Mac 编译需要 macOS 和 Swift 6。")
        else:
            print("请在 Mac 上运行 python3 scripts/check.py macos 验证此次改动。")

    if "windows" in tasks:
        configure_dotnet()
        run("dotnet", "build", "windows/NotchBase", "-c", "Release")
        run("dotnet", "run", "--project", "windows/Checks", "-c", "Release")
        if touches("windows/NotchBase/AIQuota/", "windows/QuotaChecks/", "windows/Modules/AIQuota/", "Tests/Contracts/ai-quota"):
            run("dotnet", "run", "--project", "windows/QuotaChecks", "-c", "Release")
        if touches("windows/Examples/", "windows/ExampleChecks/", "windows/LocalStatusChecks/", "Examples/LocalStatus/", "Tests/Contracts/local-status"):
            for project in ("ExampleChecks", "LocalStatusChecks"):
                run("dotnet", "run", "--project", "windows/" + project, "-c", "Release")
        if touches("windows/SDK/", "windows/SdkChecks/", "windows/NotchBase/Extensions/"):
            if sys.platform == "win32":
                run("dotnet", "run", "--project", "windows/SdkChecks", "-c", "Release")
            else:
                run("dotnet", "build", "windows/SdkChecks", "-c", "Release")
        check_bundled("windows", "windows/SDK/", "windows/Modules/", "windows/Build-Plugin.ps1",
                      "windows/Core/PluginFile.cs", "windows/Core/PluginMetadata.cs")
        if sys.platform != "win32":
            print("跨平台编译，WPF 交互需在 Windows 上验证。")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", nargs="?", choices=("macos", "windows"), help="only run the selected platform")
    parser.add_argument("--base", default="HEAD", help="compare the working tree to this Git revision")
    parser.add_argument("--plan", action="store_true", help="only show commands")
    args = parser.parse_args()
    try:
        check()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.stderr.decode(errors="replace") if error.stderr else error.returncode)
    except FileNotFoundError as error:
        raise SystemExit(f"未找到 {error.filename}，请在项目根目录核对工具链。")
