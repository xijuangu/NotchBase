#!/bin/bash
# 只运行底座测试，使用独立偏好域和测试模块。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/work
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    Sources/NotchBase/Core/IslandMotion.swift \
    Sources/NotchBase/App/AppSettings.swift \
    Sources/NotchBase/Modules/{NotchModule,ModuleRegistry,PageLayout}.swift \
    Sources/NotchBase/UI/{NotchMark,CompactSlotView}.swift \
    Tests/LayoutChecks.swift -o build/work/layout-checks
build/work/layout-checks
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    Sources/NotchBase/Core/{Log,IslandMotion,PanelSession,ScreenGeometry,FileTransfer,FileDropController}.swift \
    Sources/NotchBase/Modules/{ModuleRegistry,NotchModule,PageLayout,ModuleSettings}.swift \
    Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls,FileDragHandle,PanelFileDrop,ModuleSettingsButton}.swift \
    Tests/ModuleChecks.swift -o build/work/module-checks
build/work/module-checks
