#!/bin/bash
# 使用已登录的 macOS 图形会话和独立的临时粘贴板。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/work
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,ScreenGeometry,FileTransfer,FileDropController}.swift \
    Sources/NotchBase/UI/PanelFileDrop.swift \
    Sources/NotchBase/Modules/{NotchModule,ModuleRegistry,PageLayout}.swift \
    Tests/{TestDrag,FileDropChecks}.swift -o build/work/file-drop-checks
build/work/file-drop-checks
