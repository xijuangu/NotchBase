#!/bin/bash
# 图形会话集成测试。使用已经构建的库，不下载依赖。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/work
if [[ -f build/work/libDynamicNotchKit.a && -f build/work/DynamicNotchKit.swiftmodule ]]; then
    library=(-I build/work -L build/work -lDynamicNotchKit)
elif [[ -f .build/release/Modules/DynamicNotchKit.swiftmodule ]]; then
    library=(-I .build/release/Modules .build/release/DynamicNotchKit.build/*.o)
else
    echo "请先执行 ./scripts/build_app.sh 生成窗口库" >&2
    exit 1
fi
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${library[@]}" \
    Sources/NotchBase/Core/*.swift Sources/NotchBase/App/AppSettings.swift \
    Sources/NotchBase/Modules/{ModuleSettings,NotchModule,ModuleRegistry,PageLayout}.swift \
    Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/UI/{CompactSlotView,EmptyStateView,IconButton,NotchMark,NotchButton,ModuleCardView,NotchPanelView,PanelFileDrop,PreferenceControls,FileDragHandle}.swift \
    Tests/{TestDrag,PanelChecks}.swift -o build/work/panel-checks
build/work/panel-checks
