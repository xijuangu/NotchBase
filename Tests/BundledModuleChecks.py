"""Build the shipping modules outside the host, using the documented command."""
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
platform = sys.argv[1]
command = [sys.executable, root / "scripts/check_bundled_modules.py", platform]
result = subprocess.run(command, stdout=subprocess.PIPE, text=True)
print(result.stdout, end="", flush=True)
if result.returncode or "PASS dev.notchbase.ai-quota" not in result.stdout:
    raise SystemExit("The bundled AI quota module must build from the public Module Kit.")

version = (root / "VERSION").read_text().strip()
archive = root / "build/checks" / f"NotchBase-v{version}-ModuleKit.zip"
example = "macOS" if platform == "macos" else "Windows"
with tempfile.TemporaryDirectory() as folder:
    project = Path(folder) / "Transfer check"
    with ZipFile(archive) as kit:
        kit.extractall(folder)
    (Path(folder) / archive.stem / example / "Examples/Transfer").rename(project)
    trial = [*command, "--archive", archive, "--project", project]
    subprocess.run(trial, cwd=folder, check=True)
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
    print(f"PASS {platform} rejected {bad.name} · {diagnostic}")
