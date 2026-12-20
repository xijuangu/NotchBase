#!/bin/bash
# 图形会话集成测试。使用已经构建的库，不下载依赖。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks
method="$(cat build/build-method 2>/dev/null || true)"
if [[ "$method" == swiftc && -f build/work/libDynamicNotchKit.a && -f build/work/DynamicNotchKit.swiftmodule &&
      -f build/work/NotchBaseSDK.swiftmodule && -f build/work/NotchBaseSDK.o ]]; then
    library=(-I build/work -L build/work -lDynamicNotchKit build/work/NotchBaseSDK.o)
elif [[ "$method" == swiftpm && -f .build/release/Modules/DynamicNotchKit.swiftmodule &&
        -f .build/release/Modules/NotchBaseSDK.swiftmodule ]]; then
    library=(-I .build/release/Modules .build/release/DynamicNotchKit.build/*.o .build/release/NotchBaseSDK.build/*.o)
else
    echo "请先执行 ./scripts/build_app.sh 生成窗口库" >&2
    exit 1
fi
swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${library[@]}" \
    Sources/NotchBase/Core/*.swift Sources/NotchBase/App/{AppSettings,ModuleEditor,StatusItemController}.swift \
    Sources/NotchBase/Modules/{ModuleSettings,NotchModule,ModuleRegistry,ModuleRuntime,PageLayout}.swift \
    Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/UI/{CompactSlotView,EmptyStateView,IconButton,NotchMark,NotchButton,ModuleCardView,NotchPanelView,PanelFileDrop,PreferenceControls,FileDragHandle}.swift \
    Tests/{TestDrag,PanelChecks}.swift -o build/checks/panel-checks
build/checks/panel-checks
