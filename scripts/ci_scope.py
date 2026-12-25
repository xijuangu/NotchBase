"""Select jobs for the checked-out tree relative to the previous push or PR base."""
import os
import subprocess
import sys

BOTH = {"macos", "windows"}
FULL = BOTH | {"guide"}


def jobs(path):
    if path in (".github/workflows/verify.yml", "scripts/ci_scope.py", "Tests/CIScopeChecks.py"):
        return {"ci"}
    if path == "Tests/ModuleGuideChecks.py":
        return FULL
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
                        "scripts/build_manifest.py", "scripts/verify_entitlements.py")):
        return {"macos"}
    return BOTH


def scope(base):
    if os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch":
        if os.environ.get("WINDOWS_ONLY", "").lower() == "true":
            return {"windows", "guide"}
        return FULL
    if os.environ.get("GITHUB_REF", "").startswith(("refs/tags/v", "refs/heads/release/")):
        return FULL
    try:
        changed = subprocess.check_output(
            ["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"], stderr=subprocess.PIPE)
    except subprocess.CalledProcessError:
        print("Base revision unavailable. Running both platforms.", file=sys.stderr)
        return FULL
    tasks = set()
    for path in os.fsdecode(changed).split("\0"):
        if path:
            tasks.update(jobs(path))
    if tasks & BOTH:
        tasks.discard("kit")  # Each desktop builds and verifies its own archive.
    return tasks


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 scripts/ci_scope.py <base>")
    for task in sorted(scope(sys.argv[1])):
        print(f"{task}=true")
