#!/bin/bash
# 需要已登录图形桌面的 Apple 芯片 Mac。采样期间将指针留在远离屏幕顶边的位置。
# 每组用两个独立的标准版进程，分别预热 2 秒后测量紧凑和展开状态。
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/NotchBase.app}
seconds=${2:-5}
repeats=${3:-1}
if [[ $# -gt 3 || ! "$seconds" =~ ^[1-9][0-9]{0,3}$ || ! "$repeats" =~ ^[1-9][0-9]{0,3}$ ]]; then
    echo "用法：$0 [标准版.app] [每次采样秒数 1–9999] [重复次数 1–9999]" >&2
    exit 2
fi
[[ "$(uname -m)" == arm64 ]] || { echo "请使用 Apple 芯片 Mac。" >&2; exit 1; }
[[ -x "$app/Contents/MacOS/NotchBase" ]] || { echo "请先构建标准版或指定其路径。" >&2; exit 1; }
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/full-app.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
export TMPDIR="$stage"

swiftc -swift-version 6 -target arm64-apple-macos14.0 -O Tests/FullAppProbe.swift -o "$stage/FullAppProbe"
target=(-swift-version 6 -target arm64-apple-macos14.0 -O -wmo -parse-as-library)
swiftc "${target[@]}" -module-name NotchBaseSDK -emit-module \
    -emit-module-path "$stage/NotchBaseSDK.swiftmodule" -emit-object -o "$stage/NotchBaseSDK.o" \
    SDK/Sources/NotchBaseSDK/*.swift
swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" \
    -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
        -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' -Xlinker -dead_strip \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings,ModuleIdentity,ModuleRegistry,PageLayout,SharedCard}.swift \
    Sources/NotchBase/Modules/{PluginPackage,NativePluginLoader,PluginStore}.swift \
    Tests/AuthorTools/NativeProfile.swift -o "$stage/NativeProfile"

for ((i=0; i<12; i++)); do
    id="org.example.panel-probe-$i"
    sed "s/org.example.panel-probe/$id/" Tests/AuthorTools/PanelProbe.swift > "$stage/PanelProbe.swift"
    ./SDK/build_plugin.sh --type PanelProbe --id "$id" --title 面板采样 --version 1.0.0 --author NotchBase \
        --minimum-host-version 2.6.0 --capability actions --capability compactNotices \
        --output "$stage/$i.notchplugin" "$stage/PanelProbe.swift" >"$stage/pack.log" 2>&1 || {
            cat "$stage/pack.log" >&2
            exit 1
        }
done

# NativeProfile 在每次安装前核对 HOME、CFFIXED_USER_HOME、主目录和应用支持目录。
"$stage/FullAppProbe" "$app" "$seconds" "$repeats" native
