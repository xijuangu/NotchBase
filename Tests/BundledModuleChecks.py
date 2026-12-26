"""Build the shipping modules outside the host, using the documented command."""
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
platform = sys.argv[1]
command = [sys.executable, root / "scripts/check_bundled_modules.py", platform]
version = (root / "VERSION").read_text().strip()
archive = root / "build/checks" / f"NotchBase-v{version}-ModuleKit.zip"
example = "macOS" if platform == "macos" else "Windows"
subprocess.run([sys.executable, "scripts/package_module_kit.py", "--check"], cwd=root, check=True)
command += ["--archive", archive]
# First prove the public API in isolation, including the rejection of private host symbols.
with tempfile.TemporaryDirectory() as folder:
    project = Path(folder) / "Transfer check"
    with ZipFile(archive) as kit:
        kit.extractall(folder)
    (Path(folder) / archive.stem / example / "Examples/Transfer").rename(project)
    trial = [*command, "--project", project]
    external = subprocess.run(trial, cwd=folder, check=True, stdout=subprocess.PIPE, text=True)
    print(external.stdout, end="", flush=True)
    if "PASS org.example.transfer" not in external.stdout:
        raise SystemExit("The standalone Transfer example must build using the public settings and notice APIs.")
    # The same example gains a helper with a dependency only the host can supply.
    helper = project / "Helpers"
    helper.mkdir()
    if platform == "macos":
        bad = helper / "NeedsHost.swift"
        bad.write_text("typealias NeedsHost = ModuleRegistry\n")
        diagnostic = "ModuleRegistry"
    else:
        bad = helper / "NeedsHost.cs"
        bad.write_text("using NeedsHost = NotchBase.Core.Workspace;\n")
        diagnostic = "CS0234"
    failure = subprocess.run(trial, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if not failure.returncode or bad.name not in failure.stdout or diagnostic not in failure.stdout:
        raise SystemExit(f"Expected the compiler to reject {bad.name}.\n{failure.stdout}")
    print(f"PASS {platform} rejected {bad.name} · {diagnostic}", flush=True)

# Reuse the exact archive for the official modules.
result = subprocess.run(command, stdout=subprocess.PIPE, text=True)
print(result.stdout, end="", flush=True)

expected = {"ai-quota", "system-monitor", "quick-access", "focus-timer"}
if platform == "macos":
    expected.update({"file-shelf", "text-shelf", "calendar"})
received = [line.split()[1] for line in result.stdout.splitlines() if line.startswith("PASS dev.notchbase.")]
if result.returncode or sorted(received) != sorted("dev.notchbase." + key for key in expected):
    raise SystemExit(f"The public Module Kit should build each bundled module once. Received {received}.")
