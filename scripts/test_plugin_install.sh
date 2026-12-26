#!/bin/bash
# 从独立开发包打包示例，在独立进程内验证安装、加载、升级与恢复。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$#" -gt 4 ]]; then echo "用法：$0 [macOS SDK 目录] [2.2.2 源码目录] [2.6.0 源码目录] [2.9.0 源码目录]" >&2; exit 2; fi
kit="$(cd "${1:-$root/SDK}" && pwd)"
baseline=""
if [[ -n "${2:-}" ]]; then
    baseline="$(cd "$2" && pwd)"
    [[ "$(cat "$baseline/VERSION")" == 2.2.2 && -f "$kit/module.py" ]] || exit 2
fi
quotaBaseline=""
if [[ -n "${3:-}" ]]; then
    quotaBaseline="$(cd "$3" && pwd)"
    [[ "$(cat "$quotaBaseline/VERSION")" == 2.6.0 ]] || exit 2
fi
previous=""
if [[ -n "${4:-}" ]]; then
    previous="$(cd "$4" && pwd)"
    [[ "$(cat "$previous/VERSION")" == 2.9.0 ]] || exit 2
fi
cd "$root"
[[ "$(uname -m)" == arm64 ]] || { echo "请在 Apple 芯片 Mac 上运行原生模块测试。" >&2; exit 1; }
[[ -x "$kit/build_plugin.sh" ]] || { echo "请检查模块工具包与 build_plugin.sh 的执行权限。" >&2; exit 1; }
python3 Tests/Compatibility/verify.py
mkdir -p build/sdk-check
stage="$(mktemp -d "$PWD/build/sdk-check/install.XXXXXX")"
# Give this host its own defaults domain even when preferences are brokered by cfprefsd.
domain="NotchBaseInstall-$(uuidgen)"
host="$stage/$domain"
cleanup() {
    /usr/bin/defaults delete "$domain" >/dev/null 2>&1 || true
    rm -rf "$stage"
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/sdk-check/cache}"
export TMPDIR="$stage"

# 先编译独立的优化宿主。下面安装和更新的 Swift 源码都不参与这次链接。
target=(-swift-version 6 -target arm64-apple-macos14.0 -O -wmo -parse-as-library)
build_host() (
    local source="$1" out="$2"
    mkdir -p "$out"
    cd "$source"
    local notices=()
    if [[ -f Sources/NotchBase/Modules/NoticeQueue.swift ]]; then
        notices=(-D WITH_NOTICES Sources/NotchBase/Modules/NoticeQueue.swift)
    fi
    if [[ "$source" == "$root" ]]; then
        notices+=(-D WITH_MODULE_LIFECYCLE Sources/NotchBase/UI/ModuleSettingsButton.swift Tests/AuthorTools/InstalledDraftChecks.swift)
    fi
    if [[ "$source" == "$previous" ]]; then
        notices+=(-D PREVIOUS_HOST Sources/NotchBase/UI/{ModuleSettingsButton,PreferenceControls,IconButton}.swift)
    fi
    if [[ "$source" == "$quotaBaseline" ]]; then notices+=(-D QUOTA_BASELINE); fi
    swiftc "${target[@]}" -module-name NotchBaseSDK -emit-module \
        -emit-module-path "$out/NotchBaseSDK.swiftmodule" -emit-object -o "$out/NotchBaseSDK.o" \
        SDK/Sources/NotchBaseSDK/*.swift
    swiftc "${target[@]}" -I "$out" "$out/NotchBaseSDK.o" \
        -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
        -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' -Xlinker -dead_strip \
        Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,ScreenGeometry,FileTransfer,FileDropController}.swift \
        Sources/NotchBase/UI/PanelFileDrop.swift Sources/NotchBase/App/ModuleEditor.swift "$root/Tests/TestDrag.swift" \
        Sources/NotchBase/Modules/{NotchModule,ModuleSettings,PageLayout,ModuleRegistry,SharedCard,SharedCardModule}.swift \
        Sources/NotchBase/Modules/{PluginPackage,NativePluginLoader,PluginStore,ModuleLibrary,ModuleRuntime}.swift \
        ${notices[@]+"${notices[@]}"} \
        "$root/Tests/PluginInstallChecks.swift" "$root/Tests/AuthorTools/InstalledExampleChecks.swift" -o "$out/$domain"
)
build_host "$root" "$stage"

# 先验证公开 SDK 的页面退出、草稿保护、更新、清理和多文件项目。
profile="$stage/draft"
mkdir -p "$profile/home"
cp -R "$kit/Examples/Draft" "$profile/notes"
for version in 1.0.0 1.1.0; do
    sed -i '' 's/"1.0.0"/"'"$version"'"/' "$profile/notes/module.json"
    python3 "$kit/module.py" pack "$profile/notes"
    cp "$profile/notes/org.example.draft-$version.notchplugin" "$profile/"
done
if [[ -n "$previous" ]]; then
    prior="$stage/draft-baseline"
    mkdir -p "$prior/home"
    build_host "$previous" "$stage/previous"
    cp "$profile/"*.notchplugin "$prior/"
    cp Tests/Compatibility/Counter-222-macOS.notchplugin "$prior/Counter.notchplugin"
    CFFIXED_USER_HOME="$prior/home" HOME="$prior/home" "$stage/previous/$domain" "$prior" draft-baseline
fi
for phase in draft-install draft-restore draft-disabled; do
    CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$host" "$profile" "$phase"
done
python3 "$kit/module.py" test "$kit/Examples/Pages" --trust
echo "PASS standalone draft and paged module"

"$kit/build_plugin.sh" --example -o "$stage/Counter.notchplugin"
sed 's/initial: 1, defaults:/initial: 5, defaults:/' "$kit/Examples/Counter.swift" > "$stage/Counter.swift"
"$kit/build_plugin.sh" --type CounterModule --id org.example.counter --author NotchBase --title 随手计数 \
    --version 1.1.0 --summary '点击计数，在模块设置里调整步长' -o "$stage/Counter2.notchplugin" "$stage/Counter.swift"

# 当同一源码的标准版已经构建时，额外核对真实应用导出的 SDK 符号。
app=build/NotchBase.app/Contents
if [[ -f "$app/Resources/Source.sha256" && "$(cat "$app/Resources/Source.sha256")" == "$(python3 scripts/build_manifest.py)" ]]; then
    python3 - "$app/MacOS/NotchBase" "$stage" <<'PY'
import base64, json, subprocess, sys
from pathlib import Path

stage = Path(sys.argv[2])
image = stage / "probe.dylib"
image.write_bytes(base64.b64decode(json.loads((stage / "Counter.notchplugin").read_bytes())["payload"], validate=True))
def names(flags, file):
    lines = subprocess.check_output(["xcrun", "nm", flags, file], text=True).splitlines()
    return {s for s in lines if s.startswith("_$s12NotchBaseSDK") or "12NotchBaseSDKE" in s}

imports = names("-uj", image)
if not imports or not imports.issubset(names("-gUj", sys.argv[1])):
    raise SystemExit("标准应用缺少示例使用的 SDK 符号。")
print(f"标准应用已导出全部 {len(imports)} 个示例所需 SDK 符号")
PY
fi
for variant in current frozen; do
    profile="$stage/$variant"
    mkdir -p "$profile/home"
    cp "$stage/Counter2.notchplugin" "$profile/"
    if [[ "$variant" == frozen ]]; then
        cp Tests/Compatibility/Counter-222-macOS.notchplugin "$profile/Counter.notchplugin"
    else
        cp "$stage/Counter.notchplugin" "$profile/"
    fi
    for phase in first update enable safe remove gone; do
        CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$host" "$profile" "$phase"
    done
    echo "PASS $variant · standalone module lifecycle"
done

profile="$stage/quota"
mkdir -p "$profile/home"
./scripts/package_ai_quota.sh "$kit" "$profile/AIQuota.notchplugin"
quotaHost="$host"
if [[ -n "$quotaBaseline" ]]; then
    build_host "$quotaBaseline" "$stage/quota-baseline"
    quotaHost="$stage/quota-baseline/$domain"
fi
CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$quotaHost" "$profile" quota-import
mv "$profile/AIQuota.notchplugin" "$stage/original.notchplugin"
CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$host" "$profile" quota-upgrade

# Install the independently built examples without linking their sources into the host.
if [[ -f "$kit/module.py" ]]; then
    profile="$stage/examples"
    mkdir -p "$profile/home"
    swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" \
        "$kit/Examples/FocusLab/Module.swift" Tests/FocusLabChecks.swift -o "$stage/focus"
    "$stage/focus"
    swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" \
        "$kit/Examples/LocalStatus/Module.swift" Tests/LocalStatusChecks.swift -o "$stage/status"
    "$stage/status" Tests/Contracts/local-status.json
    ./scripts/test_module_tool.sh "$kit" "$profile"
    cp -R "$kit/Examples/Transfer" "$profile/transfer"
    cp -R Tests/AuthorTools/NoticeProbe "$profile/notices"
    python3 "$kit/module.py" test "$profile/transfer" --trust | tee "$profile/sizes"
    grep -Fq 'moduleLayout · 354 / 480 / 560 / 420' "$profile/sizes"
    python3 "$kit/module.py" test "$profile/notices" --trust --action announce | tee "$profile/messages"
    grep -Fq 'compactNotices · 6' "$profile/messages"
    for example in transfer notices; do
        python3 "$kit/module.py" pack "$profile/$example"
        cp "$profile/$example/"*.notchplugin "$profile/"
    done
    cp -R "$kit/Examples/DropCount" "$profile/drop"
    python3 "$kit/module.py" test "$profile/drop" --trust --action clear
    python3 "$kit/module.py" pack "$profile/drop"
    cp "$profile/drop/org.example.drop-count-1.0.0.notchplugin" "$profile/"
    cp -R "$kit/Examples/FocusLab" "$profile/timer"
    python3 "$kit/module.py" test "$profile/timer" --trust
    python3 "$kit/module.py" pack "$profile/timer"
    cp "$profile/timer/org.example.focus-lab-1.0.0.notchplugin" "$profile/"
    cp -R "$kit/Examples/LocalStatus" "$profile/status"
    python3 "$kit/module.py" test "$profile/status" --trust
    python3 "$kit/module.py" pack "$profile/status"
    cp "$profile/status/org.example.local-status-1.0.0.notchplugin" "$profile/"
    if [[ -n "$baseline" ]]; then
        build_host "$baseline" "$stage/old"
        upgrade="$stage/upgrade"
        mkdir -p "$upgrade/home"
        cp Tests/Compatibility/Counter-222-macOS.notchplugin "$upgrade/Counter.notchplugin"
        cp "$profile/org.example.focus-lab-1.0.0.notchplugin" "$upgrade/FocusLab.notchplugin"
        CFFIXED_USER_HOME="$upgrade/home" HOME="$upgrade/home" "$stage/old/$domain" "$upgrade" baseline
        CFFIXED_USER_HOME="$upgrade/home" HOME="$upgrade/home" "$host" "$upgrade" candidate
    fi
    for phase in examples-first examples-update examples-reopen; do
        CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$host" "$profile" "$phase"
    done
fi
