#!/bin/bash
# 只用合成屏幕与工作区协议替身，不实例化 NSApplication 或窗口。
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD/build/drop-workspace"
mkdir -p "$root"/{cache,tmp,home}
export HOME="$root/home" CFFIXED_USER_HOME="$root/home" TMPDIR="$root/tmp"
export CLANG_MODULE_CACHE_PATH="$root/cache" SWIFT_MODULECACHE_PATH="$root/cache" XDG_CACHE_HOME="$root/cache"
swiftc -swift-version 6 -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
    SDK/Sources/NotchBaseSDK/*.swift Sources/NotchBase/Modules/{NotchModule,ModuleRuntime,ModuleRegistry}.swift \
    Sources/NotchBase/App/{AppSettings,ModuleEditor}.swift Sources/NotchBase/Core/{PanelPolicy,ScreenGeometry,IslandMotion}.swift \
    Tests/WorkspaceChecks.swift -o "$root/checks"
"$root/checks"
