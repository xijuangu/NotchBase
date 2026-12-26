#!/bin/bash
# Check the standalone tool outside the app repo, including a path with spaces and non-ASCII text.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
kit="$(cd "${1:-$root/SDK}" && pwd)"
out=""
if [[ -n "${2:-}" ]]; then
    mkdir -p "$2"
    out="$(cd "$2" && pwd)"
fi
mkdir -p "$root/build/sdk-check"
temp="$(mktemp -d "$root/build/sdk-check/author.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$root/build/sdk-check/cache}"
cd "$temp"
sdk="$temp/作者 工具"
project="$temp/喝水 记录"
mkdir "$sdk"
cp -R "$kit"/{module.py,Examples,Sources,Tools,build_plugin.sh} "$sdk/"
if [[ "$kit" == "$root/SDK" ]]; then
    cp "$root"/Sources/NotchBase/{Modules/NoticeQueue,Core/NoticePresentation,UI/CompactNoticeView,Core/DropPayload}.swift "$sdk/Tools/"
fi

tool() { python3 "$sdk/module.py" "$@"; }
reject() {
    if tool "$@" > "$temp/rejected.log" 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    if grep -q Traceback "$temp/rejected.log"; then cat "$temp/rejected.log" >&2; exit 1; fi
}

tool init "$project"
test -f "$project/Module.swift"
test -f "$project/module.json"
reject init "$project"
echo "PASS standalone module project"

# Validate the entry type before authorizing a preview or replacing a previous release.
drops="$sdk/Examples/DropCount"
cp -R "$drops" "$temp/incomplete"
tool pack "$temp/incomplete"
archive=org.example.drop-count-1.0.0.notchplugin
cp "$temp/incomplete/$archive.sha256" "$temp/published.sha256"
sed -i '' 's/, "textDrop"//' "$temp/incomplete/module.json"
for command in check pack; do
    reject "$command" "$temp/incomplete"
    grep -q 'module.json.*capabilities.*textDrop' "$temp/rejected.log"
    grep -Fq '["actions", "fileDrop", "textDrop"]' "$temp/rejected.log"
done
(cd "$temp/incomplete" && cmp "$archive.sha256" "$temp/published.sha256" && shasum -a 256 -c "$archive.sha256")
echo "PASS missing textDrop rejected by check and pack without replacing the last package"

# 多文件项目只编译清单明确列出的本地源码，保留单文件项目的默认入口。
cp -R "$sdk/Examples/Pages" "$temp/pages"
printf 'this helper must stay outside the build\n' > "$temp/pages/Other.swift"
tool pack "$temp/pages"
for path in '../ListCard.swift' '/ListCard.swift' 'module.json' 'Module.swift' 'Absent.swift'; do
    sed "s|ListCard.swift|$path|" "$sdk/Examples/Pages/module.json" > "$temp/pages/module.json"
    reject pack "$temp/pages"
done
cp "$sdk/Examples/Pages/module.json" "$temp/pages/module.json"
mv "$temp/pages/ListCard.swift" "$temp/ListCard.swift"
ln -s "$temp/ListCard.swift" "$temp/pages/ListCard.swift"
reject pack "$temp/pages"
(cd "$temp/pages" && shasum -a 256 -c org.example.pages-1.1.0.notchplugin.sha256)
echo "PASS explicit multi-source project and rejected source paths"

tool test "$sdk/Examples/Pages" --trust --drop text --action complete --action complete --action clear > "$temp/pages.log"
grep -q 'PASS drop text' "$temp/pages.log"
grep -q 'PASS compactNotices · 1 ·' "$temp/pages.log"
grep -q '已执行操作 · clear' "$temp/pages.log"
echo "PASS checklist · two text rows, one result, then cleanup"

# Check and pack must compile the project without running its initializer.
cp "$project/Module.swift" "$temp/template"
cp "$root/Tests/AuthorTools/Probe.swift" "$project/Module.swift"
export PROBE_MARKER="$temp/ran" ORIGINAL_HOME="$HOME"
TMPDIR="$sdk/" TMP="$sdk/" TEMP="$sdk/" tool check "$project"
test ! -e "$PROBE_MARKER"
test ! -e "$project/org.example.hydration-1.0.0.notchplugin"
tool pack "$project"
test ! -e "$PROBE_MARKER"
(cd "$project" && shasum -a 256 -c org.example.hydration-1.0.0.notchplugin.sha256)
echo "PASS check and pack keep module code dormant"
cp "$project/module.json" "$temp/legacy"
sed 's/^{$/{"minimumHostVersion":"2.6.0","capabilities":["textDrop"],/' "$temp/legacy" > "$project/module.json"
for command in check pack; do
    reject "$command" "$project"
    grep -q 'module.json.*capabilities.*textDrop.*\[\]' "$temp/rejected.log"
done
test ! -e "$PROBE_MARKER"
mv "$temp/legacy" "$project/module.json"
echo "PASS unimplemented textDrop rejected without running the initializer"
reject dev "$project"
grep -q -- '--trust' "$temp/rejected.log"
reject test "$project"
grep -q -- '--trust' "$temp/rejected.log"
reject dev "$project" --tru
test ! -e "$PROBE_MARKER"
check_isolation() {
    local domain
    domain="$(sed -n '2p' "$PROBE_MARKER")"
    [[ "$domain" == NotchBasePreview-* ]]
    test ! -e "$(head -n 1 "$PROBE_MARKER")"
    if /usr/bin/defaults read "$domain" preview-canary >/dev/null 2>&1; then
        echo "Preview preferences survived exit" >&2
        exit 1
    fi
}
check_visibility() {
    local side="$1" expected="$2"
    PROBE_COMPACT="$side" tool test "$project" --trust
    check_isolation
    for event in expanded compact settings; do grep -qx "$event" "$PROBE_MARKER"; done
    test "$(grep -cx enabled "$PROBE_MARKER")" -eq 2
    test "$(grep -cx disabled "$PROBE_MARKER")" -eq 2
    test "$(grep -cx shown "$PROBE_MARKER")" -eq "$expected"
    test "$(grep -cx hidden "$PROBE_MARKER")" -eq "$expected"
    echo "PASS preview $side · $expected visibility intervals"
}
# Two expanded visits. Only real views resume on return to compact and on reactivation.
check_visibility icon 2
for side in leading trailing both; do check_visibility "$side" 4; done
PROBE_QUIT=1 reject test "$project" --trust
grep -q "测试提前结束" "$temp/rejected.log"
PROBE_QUIT=1 reject dev "$project" --trust
grep -q "预览提前结束" "$temp/rejected.log"
PROBE_WINDOW=1 tool dev "$project" --trust
grep -qx window "$PROBE_MARKER"
check_isolation
echo "PASS explicit trust, temporary profiles, visibility, lifecycle and preview window"
mv "$temp/template" "$project/Module.swift"

cp -R "$root/Tests/AuthorTools/LayoutProbe" "$temp/layout"
for mode in test dev; do
    tool "$mode" "$temp/layout" --trust | tee "$temp/diagnostics"
    grep -Fq 'notice.width、notice.height' "$temp/diagnostics"
    grep -Fq 'PASS continuous fallback' "$temp/diagnostics"
    if [[ "$mode" == test ]]; then grep -Fq 'indicator.width' "$temp/diagnostics"; fi
done
echo "PASS continuous layout diagnostics and per-field fallback in test and dev"

tool test "$root/Tests/AuthorTools/SettingsProbe" --trust --action settings --action settings | tee "$temp/settings.log"
test "$(grep -Fc 'PASS ModuleSettingsHost' "$temp/settings.log")" -eq 2

# Authoring mistakes are rejected before a release can replace the previous package.
cp "$project/module.json" "$temp/manifest"
sed 's/"喝水计数"/"不一致"/' "$temp/manifest" > "$project/module.json"
reject test "$project" --trust
grep -q "id 和 title" "$temp/rejected.log"
for edit in 's/"HydrationModule"/"HydrationModule()"/' 's/"1.0.0"/"1.0.0.1"/' \
    's/"org.example.hydration"/"..\/outside"/' 's/^{$/{"version": "1.0.0",/' 's/^{$/{"extra": true,/'; do
    sed "$edit" "$temp/manifest" > "$project/module.json"
    reject pack "$project"
done
mv "$temp/manifest" "$project/module.json"
mv "$project/Module.swift" "$temp/template"
ln -s "$temp/template" "$project/Module.swift"
reject pack "$project"
unlink "$project/Module.swift"
mv "$temp/template" "$project/Module.swift"
(cd "$project" && shasum -a 256 -c org.example.hydration-1.0.0.notchplugin.sha256)
echo "PASS invalid metadata, identity mismatch and source links rejected"

# Build the upgrade exercise exactly as documented, starting from the untouched template.
tool pack "$project"
sed -i '' 's/let supportsUndo = false/let supportsUndo = true/' "$project/Module.swift"
sed -i '' 's/"1.0.0"/"1.1.0"/' "$project/module.json"
tool test "$project" --trust
tool pack "$project"
(cd "$project" && shasum -a 256 -c org.example.hydration-*.sha256)
if [[ -n "$out" ]]; then
    for file in "$project"/org.example.hydration-*.notchplugin{,.sha256}; do
        test ! -L "$out/${file##*/}"
        cp "$file" "$out/"
    done
fi
echo "PASS independent hydration v1.0.0 and v1.1.0"

# Upgraded projects carry the host requirement and only the features they implement.
set_requirements() {
    python3 - "$project/module.json" "$1" "$2" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_text(encoding='utf-8'))
data.update(minimumHostVersion=sys.argv[2], capabilities=json.loads(sys.argv[3]))
path.write_text(json.dumps(data, ensure_ascii=False), encoding='utf-8')
PY
}
# Match each accepted contract case to a real entry with exactly the requested capabilities.
mkdir "$temp/requirements"
cp "$root/Tests/AuthorTools/Capabilities.swift" "$temp/requirements/Module.swift"
cp "$project/module.json" "$temp/requirements/"
python3 - "$root/Tests/Contracts/plugin-requirements.json" "$sdk/module.py" "$temp/requirements" <<'PY'
import json, pathlib, subprocess, sys
cases, tool, project = map(pathlib.Path, sys.argv[1:])
manifest = project / "module.json"
base = json.loads(manifest.read_bytes())
archive = project / f"{base['id']}-{base['version']}.notchplugin"
features = ["actions", "fileDrop", "textDrop", "compactNotices", "moduleLayout"]
entries = {
    frozenset(): "BasicCard",
    frozenset(["actions"]): "ActionCard",
    frozenset(["actions", "fileDrop", "textDrop"]): "DropCard",
    frozenset(["compactNotices"]): "NoticeCard",
    frozenset(["moduleLayout"]): "LayoutCard",
    frozenset(features): "FullCard",
}
for case in json.loads(cases.read_bytes()):
    expected = case.get("projectResult", case["result"])
    if expected == "skip":
        continue
    fields = case["fields"].copy()
    package_format = fields.pop("format")
    entry = "DropCard" if package_format == 1 else "BasicCard"
    if expected == "accept" and package_format == 2:
        entry = entries[frozenset(fields.get("capabilities", []))]
    manifest.write_text(json.dumps({**base, "type": entry, **fields}), encoding="utf-8")
    run = subprocess.run([sys.executable, tool, "pack", project], text=True, capture_output=True)
    if expected == "accept":
        assert run.returncode == 0, (case["name"], run.stderr)
        packed = json.loads(archive.read_bytes())
        assert packed["format"] == package_format, case["name"]
        if package_format == 1:
            assert "minimumHostVersion" not in packed and "capabilities" not in packed, case["name"]
        else:
            assert packed["minimumHostVersion"] == fields["minimumHostVersion"], case["name"]
            assert packed["capabilities"] == fields.get("capabilities", []), case["name"]
    else:
        message = fields["minimumHostVersion"] if expected == "upgrade" else case.get("errorField", "module.json")
        assert run.returncode and message in run.stderr and "Traceback" not in run.stderr, (case["name"], run.stderr)

# Only the entry counts. FullCard gets its five capabilities from parent classes,
# an extension and protocol inheritance. Other types in the same module never count.
for entry, fields, correction in [
    ("BasicCard", dict(minimumHostVersion="2.6.0", capabilities=features), "[]"),
    ("FullCard", dict(minimumHostVersion="2.5.0"), json.dumps(features)),
    ("FullCard", {}, "minimumHostVersion 2.6.0"),
]:
    manifest.write_text(json.dumps({**base, "type": entry, **fields}), encoding="utf-8")
    run = subprocess.run([sys.executable, tool, "check", project], text=True, capture_output=True)
    assert run.returncode and correction in run.stderr and "Traceback" not in run.stderr, (entry, run.stderr)
    if entry == "FullCard":
        assert "minimumHostVersion" in run.stderr and "2.6.0" in run.stderr, run.stderr
PY
(cd "$project" && shasum -a 256 -c org.example.hydration-*.sha256)
echo "PASS standalone host features and compatibility"

set_requirements 2.5.0 '[]'
reject test "$project" --trust
grep -q 'module.json.*capabilities.*actions' "$temp/rejected.log"
set_requirements 2.5.0 '["actions"]'
tool test "$project" --trust
echo "PASS declared and actual features agree"

# A test drop must reach the newly activated receiver before the requested quick action.
reject check "$drops" --drop files
reject test "$drops" --drop files
grep -q -- '--trust' "$temp/rejected.log"
for kind in files text; do
    tool test "$drops" --trust --drop "$kind" --action clear > "$temp/drop.log"
    grep -q "PASS drop $kind" "$temp/drop.log"
    grep -q '已执行操作 · clear' "$temp/drop.log"
done
reject test "$sdk/Examples/FocusLab" --trust --drop text
grep -q 'textDrop' "$temp/rejected.log"
echo "PASS trusted file and text input, unsupported receiver and action"
cp -R "$drops" "$temp/drag"
cat "$root/Tests/TestDrag.swift" "$root/Tests/AuthorTools/PreviewDrop.swift" >> "$temp/drag/Module.swift"
tool dev "$temp/drag" --trust | tee "$temp/preview-drop.log"
grep -q "PASS preview window" "$temp/preview-drop.log"

# Environment checks work without a project, and never create one.
TMPDIR="$sdk/" TMP="$sdk/" TEMP="$sdk/" tool doctor > "$temp/doctor.log"
grep -q 'Swift' "$temp/doctor.log"
grep -q 'macOS SDK' "$temp/doctor.log"
DEVELOPER_DIR="$temp/missing" reject doctor
grep -q 'xcrun' "$temp/rejected.log"
grep -q 'Xcode' "$temp/rejected.log"
reject doctor "$project"
test ! -e "$temp/Module.swift" && test ! -e "$temp/module.json"
echo "PASS standalone doctor"

# A compiler signal and a failed SDK lookup need different recovery hints.
mkdir "$temp/compiler-crash"
cat > "$temp/compiler-crash/xcrun" <<'SH'
#!/bin/bash
echo 'SmallVector unable to grow' >&2
echo 'While evaluating request IRGenRequest' >&2
kill -TERM "$$"
SH
chmod +x "$temp/compiler-crash/xcrun"
PATH="$temp/compiler-crash:$PATH" reject check "$project"
grep -q 'set: { model.update(' "$temp/rejected.log"
grep -q 'xcrun swiftc 收到信号' "$temp/rejected.log"
echo "PASS compiler signal, original crash diagnostic and actionable SwiftUI hint"

# Custom identities must never interpolate Swift or overwrite an existing project.
starter="$temp/我的 卡片"
reject init "$starter" --id org.example.test
reject init "$starter" --id shared.test --title 卡片 --author 示例
reject init "$starter" --id org.example.test --title $'坏\n标题' --author 示例
reject init "$starter" --id org.example.test --title $'x\357\270\217' --author 示例
test ! -e "$starter"
tool init "$starter" --id org.example.test --title '状态 "新" \(1+1)' --author 示例
reject init "$starter" --id org.example.fake --title X --author 示例
tool test "$starter" --trust
tool pack "$starter"
python3 - "$starter/org.example.test-1.0.0.notchplugin" <<'PY'
import json, pathlib, sys
info = json.loads(pathlib.Path(sys.argv[1]).read_bytes())
assert info['id'] == 'org.example.test' and info['title'] == r'状态 "新" \(1+1)' and info['author'] == '示例'
assert info['minimumHostVersion'] == '2.5.0' and info['capabilities'] == []
PY
sed -i '' 's/StarterModule/MissingType/' "$starter/module.json"
reject check "$starter"
grep -q 'module.json.*type.*MissingType' "$temp/rejected.log"
sed -i '' 's/MissingType/StarterModule/' "$starter/module.json"
printf '\nunknown declaration\n' >> "$starter/Module.swift"
reject check "$starter"
grep -q 'Module.swift:[0-9]*:[0-9]*: error:' "$temp/rejected.log"
echo "PASS custom identity, escaping and source diagnostics"

# A trusted test only runs the actions explicitly requested by the author.
entry="$temp/输入"
tool init "$entry" --id org.example.interaction --title 临时输入 --author Example
cp "$root/Tests/AuthorTools/ActionProbe.swift" "$entry/Module.swift"
sed -i '' 's/"capabilities": \[\]/"capabilities": ["actions"]/' "$entry/module.json"
tool test "$entry" --trust > "$temp/generic.log"
if grep -q "editor requested" "$temp/generic.log"; then exit 1; fi
reject test "$entry" --action edit
reject pack "$entry" --action edit
reject test "$entry" --trust --action typo
grep -q 'typo.*edit' "$temp/rejected.log"
tool test "$entry" --trust --action edit --action edit > "$temp/interactive.log"
test "$(grep -c 'PASS editor requested by action' "$temp/interactive.log")" -eq 2
grep -q 'PASS rejected stale card' "$temp/interactive.log"
PROBE_EDITOR=1 tool dev "$entry" --trust > "$temp/editor.log"
grep -q 'PASS original editor brought forward' "$temp/editor.log"
echo "PASS opt-in interactive tests, editor focus and retired card actions"
