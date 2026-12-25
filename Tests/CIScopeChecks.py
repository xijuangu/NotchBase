"""Exercise the CI selector with local Git trees, without starting a desktop runner."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

selector = Path(__file__).resolve().parents[1] / "scripts/ci_scope.py"


with tempfile.TemporaryDirectory() as repo:
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=repo, text=True).strip()

    def commit(*paths):
        for name in paths:
            path = Path(repo, name)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(name)
        git("add", "-A")
        git("commit", "-qm", "fixture")
        return git("rev-parse", "HEAD")

    def check(base, *expected, event="push", ref="refs/heads/main", windows_only=False):
        env = dict(os.environ, GITHUB_EVENT_NAME=event, GITHUB_REF=ref, WINDOWS_ONLY=str(windows_only).lower())
        run = subprocess.run([sys.executable, selector, base], cwd=repo, env=env, text=True, capture_output=True)
        if run.returncode:
            raise SystemExit(run.stderr)
        actual = set(run.stdout.splitlines())
        if actual != {name + "=true" for name in expected}:
            raise SystemExit(f"Expected {expected} for {event} {ref}, got {actual}")

    git("init", "-q")
    git("config", "commit.gpgsign", "false")
    git("config", "user.name", "CI")
    git("config", "user.email", "ci@example.invalid")
    start = commit("README.md")
    docs = commit("docs/使用 说明.md", "docs/screen.png")
    check(start)
    skill = commit("SDK/skills/one/SKILL.md", "SDK/skills/one/agents/openai.yaml", "SDK/README.md")
    check(docs, "kit", event="pull_request")
    check(start, "kit")
    mac = commit("Sources/Panel.swift", "Tests/PanelChecks.swift")
    check(skill, "macos")
    check(start, "macos")  # Desktop tasks already check the archive.
    commit("CHANGELOG.md")
    check(skill, "macos", event="pull_request")
    win = commit("windows/Core/Countdown.cs", "Tests/Compatibility/Windows/Run.ps1")
    check(mac, "windows")
    check(skill, "macos", "windows")
    git("mv", "windows/Core/Countdown.cs", "docs/moved.md")
    moved = commit()
    check(win, "windows")
    shared = commit("windows/Core/CardFile.cs")
    check(moved, "macos", "windows")
    config = commit("Tests/Contracts/cards.json", "VERSION")
    check(shared, "macos", "windows")
    commit(".github/workflows/verify.yml", "scripts/ci_scope.py", "Tests/CIScopeChecks.py", "CONTRIBUTING.md")
    check(config, "ci", event="pull_request")
    check(config, "macos", "windows", "guide", ref="refs/tags/v2.8.0")
    check(config, "macos", "windows", "guide", ref="refs/heads/release/candidate")
    check(config, "macos", "windows", "guide", event="workflow_dispatch")
    check(config, "windows", "guide", event="workflow_dispatch", windows_only=True)
    check("0" * 40, "macos", "windows", "guide")
    check("f" * 40, "macos", "windows", "guide")
    before = commit("docs/notes.md")
    commit("Tests/ModuleGuideChecks.py")
    check(before, "macos", "windows", "guide")
    print("PASS CI scope")
