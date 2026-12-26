"""Select jobs for the checked-out tree relative to the previous push or PR base."""
import os
from pathlib import Path
import subprocess
import sys

BOTH = {"macos", "windows"}
LIGHT = {"ci", "kit"}


def jobs(path):
    if path in (".github/workflows/verify.yml", "scripts/ci_scope.py", "scripts/check.py", "Tests/CIScopeChecks.py"):
        return {"ci"}
    if path in ("Tests/ModuleGuideChecks.py", "scripts/package_module_kit.py"):
        return BOTH | {"kit"}
    if path.startswith("SDK/skills/") or path in ("SDK/README.md", "Tests/ModuleKitChecks.py"):
        return {"kit"}
    if (path.endswith(".md") or path.startswith(("docs/", "Tests/Compatibility/Screens/"))
            or path == "scripts/check_docs.py"):
        return set()
    # The receiving Mac test needs the artifact produced on Windows.
    if path in ("Sources/NotchBase/Modules/SharedCard.swift", "Tests/WindowsExportChecks.swift",
                "windows/Core/CardFile.cs", "windows/DesktopChecks/CardChecks.cs"):
        return BOTH
    if path.startswith(("windows/", "Tests/Compatibility/Windows/", "Examples/Palette/Windows/")) or path.endswith(".cs"):
        return {"windows"}
    if (path.startswith(("Sources/", "App/", "SDK/", "Examples/SelectionCard/", "Examples/Palette/macOS/"))
            or path.endswith(".swift") or (path.startswith("scripts/") and path.endswith(".sh"))
            or path in ("Tests/ReleaseChecks.py", "Tests/LocalCardChecks.py", "scripts/local_cards.py",
                        "scripts/build_manifest.py", "scripts/check_sdk_exports.py", "scripts/verify_entitlements.py")):
        return {"macos"}
    return BOTH


def changed_paths(base, *, local=False):
    # Keep both sides of moves. Local checks also pick up uncommitted and new files.
    revision = [base] if local else [base, "HEAD"]
    changed = subprocess.check_output(
        ["git", "diff", "--name-only", "--no-renames", "-z", *revision, "--"], stderr=subprocess.PIPE)
    if local:
        changed += subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard", "-z"])
    return set(os.fsdecode(changed).split("\0")) - {""}


def select(paths):
    return set().union(*(jobs(path) for path in paths))


def scope(base):
    event = os.environ.get("GITHUB_EVENT_NAME")
    ref = os.environ.get("GITHUB_REF", "")
    manual = event == "workflow_dispatch"
    if manual or (event == "push" and ref.startswith(("refs/tags/v", "refs/heads/release/"))):
        windows_only = manual and os.environ.get("WINDOWS_ONLY", "").lower() == "true"
        if not windows_only and ref == "refs/tags/v" + Path("VERSION").read_text().strip():
            return BOTH | {"full"}
        return {"windows", "full"}
    try:
        tasks = select(changed_paths(base))
    except subprocess.CalledProcessError:
        print("Base revision unavailable. Checking all targets for this event.", file=sys.stderr)
        tasks = BOTH | LIGHT
    if event == "pull_request":
        return tasks - {"macos"}
    return tasks & LIGHT if event == "push" else tasks


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 scripts/ci_scope.py <base>")
    for task in sorted(scope(sys.argv[1])):
        print(f"{task}=true")
