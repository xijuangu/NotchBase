#!/bin/bash
# 可选模块集成测试。
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -ne 0 ]]; then
    echo "用法 ./scripts/test_extras.sh" >&2
    exit 2
fi
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/extras.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
mkdir -p "$stage"/{home,tmp}
export HOME="$stage/home" CFFIXED_USER_HOME="$stage/home" TMPDIR="$stage/tmp"
common=(-swift-version 6 -target "$(uname -m)-apple-macos14.0" -parse-as-library
    SDK/Sources/NotchBaseSDK/*.swift
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings,ShelfSnapshot}.swift
    Sources/NotchBase/Core/{IslandMotion,PanelSession}.swift
    Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls}.swift)
swiftc "${common[@]}" Sources/NotchBase/App/InitialLayout.swift \
    Sources/NotchBase/Modules/{ModuleRegistry,ModuleRuntime,NoticeQueue,PageLayout}.swift \
    Sources/NotchBase/Extras/*.swift Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/AIQuota/*.swift \
    Sources/NotchBase/Core/{Log,FileTransfer}.swift Sources/NotchBase/UI/FileDragHandle.swift \
    Tests/ExtraChecks.swift -o "$stage/extras"
"$stage/extras"
