#!/bin/bash
# 使用已登录的 macOS 图形会话和独立的临时粘贴板。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    SDK/Sources/NotchBaseSDK/*.swift \
    Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,ScreenGeometry,DropPayload,FileTransfer,FileDropController}.swift \
    Sources/NotchBase/UI/PanelFileDrop.swift \
    Sources/NotchBase/Modules/{NotchModule,ModuleIdentity,ModuleRegistry,PageLayout}.swift \
    Tests/{TestDrag,FileDropChecks}.swift -o build/checks/file-drop-checks
build/checks/file-drop-checks
