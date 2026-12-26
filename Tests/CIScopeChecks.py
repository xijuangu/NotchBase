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

    def local_plan(*args):
        return subprocess.check_output(
            [sys.executable, selector.with_name("check.py"), "--plan", *args], cwd=repo, text=True)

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
    check(skill)  # A normal push never requests a desktop, even for application code.
    check(skill, event="pull_request")
    check(start, "kit", event="pull_request")
    plan = local_plan("--base", skill)
    if "build_app.sh --check" not in plan or "test.sh --core" not in plan or "dotnet" in plan:
        raise SystemExit(plan)
    check(start, "kit")
    commit("CHANGELOG.md")
    check(skill, event="pull_request")
    win = commit("windows/Core/Countdown.cs", "Tests/Compatibility/Windows/Run.ps1")
    check(mac)
    check(mac, "windows", event="pull_request")
    check(skill, "windows", event="pull_request")
    git("mv", "windows/Core/Countdown.cs", "docs/moved.md")
    moved = commit()
    check(win, "windows", event="pull_request")
    shared = commit("windows/Core/CardFile.cs")
    check(moved)
    check(moved, "windows", event="pull_request")
    Path(repo, "VERSION").write_text("2.8.0")
    config = commit("Tests/Contracts/cards.json")
    check(shared, "windows", event="pull_request")
    commit(".github/workflows/verify.yml", "scripts/ci_scope.py", "Tests/CIScopeChecks.py", "CONTRIBUTING.md")
    check(config, "ci", event="pull_request")
    check(config, "ci")
    tag = "refs/tags/v2.8.0"
    check(config, "macos", "windows", "full", ref=tag)
    check(config, "macos", "windows", "full", event="workflow_dispatch", ref=tag)
    check(config, "windows", "full", event="workflow_dispatch", ref=tag, windows_only=True)
    check(config, "windows", "full", ref="refs/heads/release/candidate")
    check(config, "windows", "full", ref=tag + "-rc.1")
    check(config, "windows", "full", ref="refs/tags/v2.7.0")
    check(config, "windows", "full", event="workflow_dispatch")
    check(config, "windows", "full", event="workflow_dispatch", windows_only=True)
    check("0" * 40, "kit", "ci")
    check("f" * 40, "kit", "ci", "windows", event="pull_request")
    before = commit("docs/notes.md")
    commit("Tests/ModuleGuideChecks.py")
    check(before, "kit")
    check(before, "kit", "windows", event="pull_request")

    # Staged, unstaged and untracked files all count, including moves out of source directories.
    Path(repo, "docs/notes.md").write_text("revised")
    basic = local_plan()
    if "check_docs.py" not in basic or "dotnet" in basic or "build_app" in basic:
        raise SystemExit(basic)
    Path(repo, "windows/new.cs").touch()
    if "windows/NotchBase" not in local_plan():
        raise SystemExit("new Windows file not detected")
    git("add", "windows/new.cs")
    Path(repo, "Sources/Panel.swift").write_text("changed")
    plan = local_plan()
    if "windows/Checks" not in plan or "build_app.sh --check" not in plan:
        raise SystemExit(plan)
    if any(step in plan for step in ("publish", "Installer/", "Performance", "InputChecks", "package_release")):
        raise SystemExit("unexpected release work in the quick checks")

    # Editing a Skill next to application code should only add the offline kit.
    Path(repo, "SDK/skills/one/SKILL.md").write_text("updated")
    plan = local_plan()
    if "package_module_kit.py --check" not in plan or "test_sdk.sh" in plan:
        raise SystemExit(plan)
    sdk = commit("Tests/Contracts/ai-quota.json", "SDK/Sources/Module.swift", "windows/SDK/Module.cs")
    plan = local_plan("--base", "HEAD^1")
    for step in ("test_sdk.sh", "windows/SdkChecks", "test_ai_quota.sh", "windows/QuotaChecks"):
        if step not in plan:
            raise SystemExit(plan)
    for platform in ("macos", "windows"):
        if f"check_bundled_modules.py {platform}" not in plan:
            raise SystemExit(plan)
    policy = commit("AGENTS.md", "docs/SDK-PARITY.md", "SDK/skills/one/references/topic.md")
    check(sdk, "kit", event="pull_request")
    plan = local_plan("--base", sdk)
    if "package_module_kit.py --check" not in plan or any(s in plan for s in ("bundled", "dotnet", "build_app")):
        raise SystemExit(plan)
    mac_quota = commit("Sources/NotchBase/AIQuota/Module.swift")
    plan = local_plan("--base", policy)
    if "check_bundled_modules.py macos" not in plan or "check_bundled_modules.py windows" in plan:
        raise SystemExit(plan)
    win_quota = commit("windows/NotchBase/AIQuota/Module.cs")
    plan = local_plan("--base", mac_quota)
    if "check_bundled_modules.py windows" not in plan or "check_bundled_modules.py macos" in plan:
        raise SystemExit(plan)
    commit("scripts/check_bundled_modules.py")
    plan = local_plan("windows", "--base", win_quota)
    if "Tests/BundledModuleChecks.py windows" not in plan or "Tests/BundledModuleChecks.py macos" in plan:
        raise SystemExit(plan)
    print("PASS CI scope")
