#!/bin/bash
# 由 test_plugin_install.sh 在旧版宿主写出批准记录后调用。每个阶段只使用临时用户目录。
set -euo pipefail
kit="$1"
prior="$2"
archive="${3:-}"
cd "$(dirname "$0")/.."
stage="$(mktemp -d "$PWD/build/sdk-check/bundles.XXXXXX")"
domain="NotchBaseBundle-$(uuidgen)"
host="$stage/$domain"
cleanup() {
    /usr/bin/defaults delete "$domain" >/dev/null 2>&1 || true
    rm -rf "$stage"
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/sdk-check/cache}"
profile="$stage/test"
mkdir -p "$profile/home" "$stage/updates" "$stage/tmp"
cp -R "$prior/plugins" "$prior/prefs.plist" "$profile/"
export TMPDIR="$stage/tmp"
if [[ -z "$archive" ]]; then
    python3 scripts/package_module_kit.py --check
    archive="$PWD/build/checks/NotchBase-v$(cat VERSION)-ModuleKit.zip"
fi

# 每个项目只编译清单列出的源码。独立包在宿主编译和运行时分离。
python3 scripts/check_bundled_modules.py macos --archive "$archive" --output-dir "$profile"
cp Sources/NotchBase/FocusTimer/{*.swift,module.json} "$stage/updates/"
sed -i '' 's/"1.0.0"/"1.0.1"/' "$stage/updates/module.json"
python3 "$kit/module.py" pack "$stage/updates"
cp "$stage/updates/dev.notchbase.focus-timer-1.0.1.notchplugin" "$profile/"

# 检查标准版真实导出表，覆盖所有插件使用的 SwiftUI 扩展以及 SDK 声明。
python3 scripts/check_sdk_exports.py "$profile/"*.notchplugin

target=(-swift-version 6 -target arm64-apple-macos14.0 -O -wmo -parse-as-library)
swiftc "${target[@]}" -module-name NotchBaseSDK -emit-module \
    -emit-module-path "$stage/NotchBaseSDK.swiftmodule" -emit-object -o "$stage/NotchBaseSDK.o" \
    SDK/Sources/NotchBaseSDK/*.swift
swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" \
    -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
    -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' -Xlinker -dead_strip \
    Sources/NotchBase/{Modules,BuiltIn,Extras,SystemMonitor,FileShelf,QuickAccess,TextShelf,FocusTimer,Calendar,AIQuota}/*.swift \
    Sources/NotchBase/Core/{Log,DropPayload,FileTransfer,IslandMotion,PanelSession}.swift \
    Sources/NotchBase/App/{AppSettings,InitialLayout,ModuleEditor}.swift \
    Tests/AuthorTools/{InstalledBundledChecks,InstalledShelfChecks,InstalledAppChecks}.swift -o "$host"
for phase in install safe reopen enable restored; do
    CFFIXED_USER_HOME="$profile/home" HOME="$profile/home" "$host" "$profile" "$phase"
    if [[ "$phase" == install ]]; then
        mkdir "$stage/downloads"
        mv "$profile/"*.notchplugin "$stage/downloads/"
    fi
done
