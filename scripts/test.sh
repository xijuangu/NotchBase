#!/bin/bash
# 所有检查使用隔离偏好域。图形会话测试单独运行。
set -euo pipefail
if [[ $# -gt 1 || ( $# == 1 && "${1:-}" != "--core" ) ]]; then
    echo "用法 ./scripts/test.sh [--core]" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/run.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
target=(-swift-version 6 -target "$(uname -m)-apple-macos14.0")
base=(SDK/Sources/NotchBaseSDK/*.swift Sources/NotchBase/Modules/{NotchModule,ModuleRegistry,ModuleSettings,ShelfSnapshot,PageLayout,NoticeQueue}.swift)
settings=(Sources/NotchBase/App/AppSettings.swift)
builtins=(
    Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,ScreenGeometry,FileTransfer,FileDropController}.swift
    Sources/NotchBase/BuiltIn/*.swift
    Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls,FileDragHandle,PanelFileDrop,ModuleSettingsButton}.swift
)
run_check() {
    local name="$1"
    shift
    swiftc "${target[@]}" "$@" "Tests/$name.swift" -o "$stage/$name"
    "$stage/$name"
}

run_check NoticeQueueChecks SDK/Sources/NotchBaseSDK/*.swift Sources/NotchBase/Modules/NoticeQueue.swift
run_check NoticePresentationChecks "${base[@]}" Sources/NotchBase/Core/NoticePresentation.swift
run_check LayoutChecks "${base[@]}" "${settings[@]}" Sources/NotchBase/Core/{IslandMotion,PanelSession}.swift \
    Sources/NotchBase/UI/{NotchMark,CompactSlotView,ModuleCardView}.swift
run_check DisplayChecks "${settings[@]}" Sources/NotchBase/Core/{ScreenGeometry,PanelPolicy}.swift
run_check RuntimeChecks "${base[@]}" "${settings[@]}" \
    Sources/NotchBase/{Core/FileTransfer,Modules/ModuleRuntime}.swift
run_check ModuleChecks "${base[@]}" "${builtins[@]}"
run_check BuiltInChecks "${base[@]}" "${builtins[@]}"
if [[ "${1:-}" != "--core" ]]; then ./scripts/test_sdk.sh; fi
run_check SharedCardChecks Sources/NotchBase/Modules/SharedCard.swift
run_check SharedLibraryChecks "${base[@]}" Sources/NotchBase/Core/IslandMotion.swift \
    Sources/NotchBase/Modules/{SharedCard,SharedCardModule,ModuleLibrary,PluginPackage,PluginStore,NativePluginLoader}.swift
run_check PluginChecks "${base[@]}" Sources/NotchBase/Core/IslandMotion.swift \
    Sources/NotchBase/Modules/{ModuleRuntime,SharedCard,SharedCardModule,ModuleLibrary,PluginPackage,PluginStore,NativePluginLoader}.swift
python3 Tests/LocalCardChecks.py

# 四张可选卡片使用隔离环境和系统服务替身，无需实际授权。
for module in QuickAccess TextShelf FocusTimer Calendar; do
    run_check "${module}Checks" "${base[@]}" \
        Sources/NotchBase/Core/{PanelSession,IslandMotion}.swift \
        Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls}.swift \
        "Sources/NotchBase/Extras/${module}"*.swift
done
