#!/bin/bash
# 独立的无界面探针，只编译模块和路由代码。所有构建产物均在 build/perf 下。
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$PWD/build/perf"
mkdir -p "$dir"/{home,tmp,cache}
export HOME="$dir/home" TMPDIR="$dir/tmp" CLANG_MODULE_CACHE_PATH="$dir/cache"
swiftc -O -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    SDK/Sources/NotchBaseSDK/*.swift \
    Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,FileTransfer}.swift \
    Sources/NotchBase/Modules/{ModuleRegistry,NotchModule,PageLayout,ModuleSettings,ShelfSnapshot}.swift \
    Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls,FileDragHandle}.swift \
    Tests/PerformanceProbe.swift -o "$dir/probe"
"$dir/probe"
