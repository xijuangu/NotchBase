#!/bin/bash
# 所有检查使用隔离偏好域。图形会话测试单独运行。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/run.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
target=(-swift-version 6 -target "$(uname -m)-apple-macos14.0")
base=(SDK/Sources/NotchBaseSDK/*.swift Sources/NotchBase/Modules/{NotchModule,ModuleRegistry,ModuleSettings,PageLayout}.swift)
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

run_check LayoutChecks "${base[@]}" "${settings[@]}" Sources/NotchBase/Core/IslandMotion.swift \
    Sources/NotchBase/UI/{NotchMark,CompactSlotView}.swift
run_check DisplayChecks "${settings[@]}" Sources/NotchBase/Core/{ScreenGeometry,PanelPolicy}.swift
run_check RuntimeChecks "${base[@]}" "${settings[@]}" \
    Sources/NotchBase/{Core/FileTransfer,Modules/ModuleRuntime}.swift
run_check ModuleChecks "${base[@]}" "${builtins[@]}"
run_check BuiltInChecks "${base[@]}" "${builtins[@]}"
./scripts/test_sdk.sh
run_check SharedCardChecks Sources/NotchBase/Modules/SharedCard.swift
run_check SharedLibraryChecks "${base[@]}" Sources/NotchBase/Core/IslandMotion.swift \
    Sources/NotchBase/Modules/{SharedCard,SharedCardModule,SharedCardLibrary}.swift
python3 Tests/LocalCardChecks.py

# 六张卡片使用隔离的工作区、时间、系统权限与设备替身，无需 SwiftTerm 或实际授权。
for module in QuickAccess TextShelf Battery FocusTimer Calendar Music; do
    run_check "${module}Checks" "${base[@]}" \
        Sources/NotchBase/Core/{PanelSession,IslandMotion}.swift \
        Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls}.swift \
        "Sources/NotchBase/Extras/${module}Module.swift"
done
