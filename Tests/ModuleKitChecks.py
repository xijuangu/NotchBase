"""Inspect the archive as delivered. Never import the packager or project code."""
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
name = f"NotchBase-v{version}-ModuleKit"
package = root / "build" / "release" / (name + ".zip")
sha = hashlib.sha256(package.read_bytes()).hexdigest()
if package.with_suffix(".zip.sha256").read_text().strip() != f"{sha}  {package.name}":
    raise SystemExit("Module Kit checksum mismatch")

with ZipFile(package) as z:
    paths = z.namelist()
    if len(set(paths)) != len(paths) or any(not p.startswith(name + "/") or ".." in p.split("/") for p in paths):
        raise SystemExit("Unexpected archive layout")
    for path in paths:
        if path.endswith((".dll", ".notchplugin", ".dylib", ".pdb")) or "LocalModules" in path:
            raise SystemExit("The public kit carries only SDK sources, docs and examples")
        z.read(path).decode("utf-8")

    def read(path):
        item = f"{name}/{path}"
        if item not in paths or not z.read(item).strip():
            raise SystemExit(f"Missing or empty kit file: {path}")
        return z.read(item).decode("utf-8")

    if read("VERSION").strip() != version or not read("LICENSE").startswith("MIT License"):
        raise SystemExit("Kit version or license mismatch")
    for item in ("macOS/module.py", "Windows/Module.ps1", "macOS/Tools/Preview.swift", "Windows/Tools/Preview.cs",
                 "Windows/NotchBase/Platform/ModuleDrop.cs", "Windows/Core/DropText.cs", "Windows/Core/PageMeasurement.cs",
                 "skills/notchbase-module-dev/SKILL.md", "skills/notchbase-module-dev/agents/openai.yaml"):
        read(item)
    for example in ("Build", "Quota", "Services"):
        data = json.loads(read(f"Data/{example}.json"))
        if not data["title"] or not data["items"]:
            raise SystemExit(f"Missing example content for {example}")
    for api in ("ModuleLayout", "CompactNotice"):
        read(f"macOS/Sources/NotchBaseSDK/{api}.swift")
        read(f"Windows/SDK/{api}.cs")
    for source in ("SDK/CompactIndicator.cs", "NotchBase/Panel/IndicatorLine.cs",
                   "NotchBase/Extensions/IndicatorState.cs", "Examples/Quota/Module.cs"):
        read("Windows/" + source)
    if read("Windows/NotchBase/app.manifest") != (root / "windows/NotchBase/app.manifest").read_text():
        raise SystemExit("The preview must use the desktop's per-monitor DPI settings")
    quota = json.loads(read("Windows/Examples/Quota/module.json"))
    if quota["minimumHostVersion"] != "2.7.0" or quota["capabilities"] != ["moduleLayout"]:
        raise SystemExit("The quota indicator must declare its layout and first compatible Windows host")
    for sample in ("FocusLab", "LocalStatus", "DropCount", "Transfer"):
        manifests = []
        for os, src in (("macOS", "swift"), ("Windows", "cs")):
            folder = f"{os}/Examples/{sample}"
            read(f"{folder}/Module.{src}")
            manifests.append(json.loads(read(f"{folder}/module.json")))
        if manifests[0] != manifests[1]:
            raise SystemExit(f"{sample} has different identities on macOS and Windows")
        if sample == "DropCount" and (manifests[0].get("minimumHostVersion") != "2.5.0" or
                                     manifests[0].get("capabilities") != ["actions", "fileDrop", "textDrop"]):
            raise SystemExit("DropCount needs all three host entry points")
        if sample == "Transfer" and (manifests[0].get("minimumHostVersion") != "2.6.0" or
                                     manifests[0].get("capabilities") != ["compactNotices", "moduleLayout"]):
            raise SystemExit("Transfer needs notification and layout support")
    print(f"PASS Module Kit {version} · {len(paths)} source files · {sha}")
