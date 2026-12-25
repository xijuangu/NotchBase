"""Build the exercise from the delivered Markdown and a fresh copy of Transfer."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("platform", type=Path, help="Unpacked macOS or Windows directory")
parser.add_argument("--trust", action="store_true", help="Run the reviewed example with the guide's demo action")
args = parser.parse_args()
kit = args.platform.resolve()
mac = kit.name == "macOS"
if not mac and kit.name != "Windows":
    parser.error("Choose the macOS or Windows directory inside a Module Kit")

guide = kit.parent / "skills/notchbase-module-dev/references/notices.md"
exercise = guide.read_text(encoding="utf-8").split("### 给示例加可测试的操作")[-1]
language = "swift" if mac else "csharp"
snippet, = re.findall(rf"^```{language}\n(.*?)^```", exercise, flags=re.M | re.S)
capabilities, = re.findall(r'`(\["actions", .+?\])`', exercise)
with tempfile.TemporaryDirectory(prefix="Module Guide ") as work:
    project = Path(work) / "TransferLab"
    shutil.copytree(kit / "Examples/Transfer", project)
    manifest = project / "module.json"
    data = json.loads(manifest.read_text(encoding="utf-8"))
    data["capabilities"] = json.loads(capabilities)
    manifest.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    source = project / ("Module.swift" if mac else "Module.cs")
    code = source.read_text(encoding="utf-8")
    if mac:
        code += "\n" + snippet
        tool = [sys.executable, str(kit / "module.py")]
        options = ["--trust", "--action"]
    else:
        prefix, rest = code.split("ICompactNoticeProvider\n{", 1)
        code = prefix + "ICompactNoticeProvider, IModuleActionProvider\n{\n" + snippet + rest
        tool = ["pwsh", "-NoProfile", "-File", str(kit / "Module.ps1")]
        options = ["-Trust", "-InvokeAction"]
    source.write_text(code, encoding="utf-8")
    if not args.trust:
        subprocess.run([*tool, "check", str(project)], cwd=kit, check=True)
    else:
        widths = b"354 / 480 / 560 / 420" if mac else b"356 / 480 / 560 / 420"
        for action, count in (("progress", b"1"), ("demo", b"2")):
            result = subprocess.run([*tool, "test", str(project), *options, action], cwd=kit, stdout=subprocess.PIPE)
            sys.stdout.buffer.write(result.stdout)
            result.check_returncode()
            notices = re.search(rb"PASS compactNotices [^0-9\r\n]*([0-9]+)", result.stdout)
            if not notices or notices[1] != count or widths not in result.stdout:
                raise SystemExit(f"Check the notification count and card widths for TransferLab {action}")
