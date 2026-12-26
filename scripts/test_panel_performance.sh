#!/bin/bash
# 用已构建的窗口库、正式宿主代码和独立原生包采样。需要 Apple 芯片 Mac 和已登录的图形桌面。
# 默认 100 轮。长测示例：./scripts/test_panel_performance.sh 1000 60
set -euo pipefail
cd "$(dirname "$0")/.."
cycles=${1:-100}
seconds=${2:-2}
if [[ $# -gt 2 || ! "$cycles" =~ ^[1-9][0-9]{0,4}$ || ! "$seconds" =~ ^[1-9][0-9]{0,3}$ ]]; then
    echo "用法：$0 [开合次数 1–99999] [各静态场景采样秒数 1–9999]" >&2
    exit 2
fi
[[ "$(uname -m)" == arm64 ]] || { echo "请使用 Apple 芯片 Mac。" >&2; exit 1; }
method="$(cat build/build-method 2>/dev/null || true)"
if [[ "$method" == swiftc && -f build/work/libDynamicNotchKit.a && -f build/work/DynamicNotchKit.swiftmodule ]]; then
    library=(-I build/work -L build/work -lDynamicNotchKit)
elif [[ "$method" == swiftpm && -f .build/release/Modules/DynamicNotchKit.swiftmodule ]]; then
    library=(-I .build/release/Modules .build/release/DynamicNotchKit.build/*.o)
else
    echo "请先执行 ./scripts/build_app.sh 生成窗口库。" >&2
    exit 1
fi
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/panel-perf.XXXXXX")"
domain="NotchBasePanelPerf-$(uuidgen)"
host="$stage/$domain"
suite=""
clear_suite() {
    if [[ -n "$suite" ]]; then
        # cfprefsd 可能在真实用户的偏好目录里留下空 plist。仅限本次生成的 UUID。
        /usr/bin/defaults delete "dev.notchbase.panel-perf.$suite" >/dev/null 2>&1 || true
        rm -f "$HOME/Library/Preferences/dev.notchbase.panel-perf.$suite.plist"
        suite=""
    fi
}
cleanup() {
    clear_suite
    /usr/bin/defaults delete "$domain" >/dev/null 2>&1 || true
    rm -rf "$stage"
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
export TMPDIR="$stage"

target=(-swift-version 6 -target arm64-apple-macos14.0 -O -wmo -parse-as-library)
swiftc "${target[@]}" -module-name NotchBaseSDK -emit-module \
    -emit-module-path "$stage/NotchBaseSDK.swiftmodule" -emit-object -o "$stage/NotchBaseSDK.o" \
    SDK/Sources/NotchBaseSDK/*.swift
swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" "${library[@]}" \
    -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
        -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' -Xlinker -dead_strip \
    Sources/NotchBase/Core/*.swift Sources/NotchBase/App/AppSettings.swift \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings,ModuleIdentity,ModuleRegistry,NoticeQueue,PageLayout,SharedCard,SharedCardModule}.swift \
    Sources/NotchBase/Modules/{PluginPackage,NativePluginLoader,PluginStore,ModuleLibrary}.swift \
    Sources/NotchBase/UI/{CompactSlotView,CompactNoticeView,EmptyStateView,NotchMark,ModuleCardView,NotchPanelView,RecentNoticesView,PanelFileDrop}.swift \
    Tests/PanelPerformanceChecks.swift -o "$host"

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

# 每个规模独立进程，预热和编译时间排除在采样之外。
sample() {
    local home="$stage/home-$1-$2"
    suite="$(uuidgen)"
    mkdir "$home"
    HOME="$home" CFFIXED_USER_HOME="$home" "$host" "$stage" "$1" "$2" "$3" "$seconds" "$suite"
    clear_suite
}
for count in 0 1 6 12 10; do sample "$count" 1 0; done
sample 10 5 "$cycles"
