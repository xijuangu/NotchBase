"""Inspect the archive as delivered. Never import the packager or project code."""
import argparse
import hashlib
import json
from pathlib import Path
import posixpath
import re
from urllib.parse import unquote
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
name = f"NotchBase-v{version}-ModuleKit"
cli = argparse.ArgumentParser()
cli.add_argument("archive", nargs="?", type=Path, default=root / "build" / "release" / (name + ".zip"))
package = cli.parse_args().archive
if not re.fullmatch(re.escape(name) + r"(?:-r(?:[2-9]|[1-9][0-9]+))?\.zip", package.name):
    raise SystemExit("Check the Module Kit version and revision")
name = package.stem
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
    # Both entry points must work with just the unzipped kit, even offline.
    skill = "skills/notchbase-module-dev/"
    links = {}
    for path in paths:
        if not path.endswith(".md"):
            continue
        source = path[len(name) + 1:]
        links[source] = set()
        body = re.sub(r"^```.*?^```", "", read(source), flags=re.M | re.S)
        for link in re.findall(r"\]\(([^)\s]+)\)", body):
            if link.startswith("https://"):
                continue
            filename = unquote(link).split("#", 1)[0]
            target = posixpath.normpath(posixpath.join(posixpath.dirname(source), filename)) if filename else source
            read(target)
            links[source].add(target)
    for guide in ("capabilities", "patterns", "authoring", "notices", "layout"):
        ref = f"{skill}references/{guide}.md"
        for entry in ("README.md", skill + "SKILL.md"):
            if ref not in links[entry]:
                raise SystemExit(f"{entry} must link to the offline {guide} guide")
    for item in ("macOS/module.py", "Windows/Module.ps1", "macOS/Tools/Preview.swift", "macOS/Tools/DropPayload.swift",
                 "Windows/Tools/Preview.cs",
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
    for platform, sample, code, files in (
        ("macOS", "Pages", "swift", ["Module.swift", "ListCard.swift"]),
        ("macOS", "Draft", "swift", ["Module.swift"]),
        ("Windows", "Session", "cs", ["Module.cs"]),
        ("Windows", "Pages", "cs", ["Module.cs", "Checklist.cs"]),
    ):
        project = f"{platform}/Examples/{sample}"
        info = json.loads(read(f"{project}/module.json"))
        if info["minimumHostVersion"] != "2.10.0" or info.get("sources", [f"Module.{code}"]) != files:
            raise SystemExit(f"Check the SDK 2.10.0 example project {sample}")
        for source in files:
            read(f"{project}/{source}")
    for sample in ("FocusLab", "LocalStatus", "DropCount", "Transfer", "Pages"):
        manifests = []
        for os, src in (("macOS", "swift"), ("Windows", "cs")):
            folder = f"{os}/Examples/{sample}"
            read(f"{folder}/Module.{src}")
            manifests.append(json.loads(read(f"{folder}/module.json")))
        if sample == "Pages":
            for manifest in manifests:
                manifest.pop("sources")
            if manifests[0]["capabilities"] != ["actions", "textDrop", "compactNotices", "moduleLayout"]:
                raise SystemExit("Check the host features of the multi-page checklist")
        if manifests[0] != manifests[1]:
            raise SystemExit(f"{sample} has different identities on macOS and Windows")
        if sample == "DropCount" and (manifests[0].get("minimumHostVersion") != "2.5.0" or
                                     manifests[0].get("capabilities") != ["actions", "fileDrop", "textDrop"]):
            raise SystemExit("DropCount needs all three host entry points")
        if sample == "Transfer" and (manifests[0].get("version") != "1.1.0" or
                                     manifests[0].get("minimumHostVersion") != "2.9.0" or
                                     manifests[0].get("capabilities") != ["compactNotices", "moduleLayout"]):
            raise SystemExit("Transfer 1.1.0 needs NotchBase 2.9.0 for settings and explicit results")
    print(f"PASS Module Kit {version} · {len(paths)} source files · {sha}")
