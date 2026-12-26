#!/bin/bash
# 分别编译 SDK、外部卡片与调用方，避免同一目标内可见的 internal 声明掩盖权限问题。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/sdk-check
stage="$(mktemp -d "$PWD/build/sdk-check/test.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/sdk-check/cache}"
export TMPDIR="$stage"
target=(-swift-version 6 -target "$(uname -m)-apple-macos14.0" -parse-as-library)
sdk=(SDK/Sources/NotchBaseSDK/*.swift)
sample=(Examples/SelectionCard/Sources/SelectionCard/*.swift)

compile_library() {
    local name="$1"
    shift
    swiftc "${target[@]}" -I "$stage" -module-name "$name" -wmo \
        -emit-module -emit-module-path "$stage/$name.swiftmodule" \
        -emit-object -o "$stage/$name.o" "$@"
}
compile_library NotchBaseSDK "${sdk[@]}"
compile_library SelectionCard "${sample[@]}"
swiftc "${target[@]}" -I "$stage" Tests/SDKChecks.swift \
    "$stage/SelectionCard.o" "$stage/NotchBaseSDK.o" -o "$stage/checks"
"$stage/checks"
swiftc "${target[@]}" -I "$stage" Tests/ModuleLayoutChecks.swift "$stage/NotchBaseSDK.o" -o "$stage/layout"
"$stage/layout"
swiftc "${target[@]}" -I "$stage" Tests/TransferChecks.swift SDK/Examples/Transfer/Module.swift \
    "$stage/NotchBaseSDK.o" -o "$stage/transfer-checks"
"$stage/transfer-checks"
swiftc "${target[@]}" -I "$stage" Tests/PagesChecks.swift SDK/Examples/Pages/*.swift \
    "$stage/NotchBaseSDK.o" -o "$stage/pages-checks"
"$stage/pages-checks"

# 个人构建同时有应用内别名和外部模块的公开声明，验证二者的访问级别兼容。
swiftc "${target[@]}" -typecheck -I "$stage" "${sample[@]}" \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings}.swift

# 单目标测试不会额外链接编译好的 SDK。
swiftc "${target[@]}" -typecheck "${sdk[@]}" "${sample[@]}" \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings}.swift

# 先链接调用方，随后仅用可独立分发的 SDK 编译两个模块。
if [[ "$(uname -m)" == arm64 ]]; then
    swiftc "${target[@]}" -I "$stage" "$stage/NotchBaseSDK.o" \
        -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
        -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' \
        Sources/NotchBase/Modules/{SharedCard,PluginPackage,NativePluginLoader}.swift Tests/NativePluginLoaderChecks.swift \
        -o "$stage/native-checks"
    kit="$stage/Module Kit"
    mkdir -p "$kit"
    cp -R SDK/{Sources,Examples,build_plugin.sh} "$kit/"
    # 新类型即使只用于可选转换，也会给旧进程引入无法解析的符号。
    sed 's/CompactNoticeHost/CompactNoticeDelivery/g' Tests/AuthorTools/NoticeProbe/Module.swift > "$stage/Notice.swift"
    if "$kit/build_plugin.sh" --type NoticeProbe --id org.example.notice-probe --title 构建进度 \
        --author Example --version 1.0.0 --minimum-host-version 2.8.1 --capability actions --capability compactNotices \
        -o "$stage/too-old.notchplugin" "$stage/Notice.swift" >"$stage/too-old.log" 2>&1; then
        echo "引用结果与进度接口的模块应要求 2.9.0" >&2
        exit 1
    fi
    grep -q 'minimumHostVersion.*2.9.0' "$stage/too-old.log"
    if "$kit/build_plugin.sh" --type SettingsProbe --id org.example.settings-probe --title 设置示例 \
        --author Example --version 1.0.0 --minimum-host-version 2.8.1 --capability actions \
        -o "$stage/settings.notchplugin" Tests/AuthorTools/SettingsProbe/Module.swift >"$stage/settings.log" 2>&1; then
        echo "引用模块设置入口的独立包应要求 2.9.0" >&2
        exit 1
    fi
    grep -q 'minimumHostVersion.*2.9.0' "$stage/settings.log"
    for example in Pages Draft; do
        cp -R "$kit/Examples/$example" "$stage/$example"
        sed -i '' 's/"2.10.0"/"2.9.0"/' "$stage/$example/module.json"
        if python3 SDK/module.py check "$stage/$example" > "$stage/$example.log" 2>&1; then
            echo "使用新控件或工作保护的模块应要求 2.10.0" >&2
            exit 1
        fi
        grep -q 'minimumHostVersion.*2.10.0' "$stage/$example.log"
    done
    (cd "$kit" && ./build_plugin.sh --example -o "$stage/Counter.notchplugin")
    "$kit/build_plugin.sh" --type SelectionCard --id example.selection-count --title 字符统计 \
        --author NotchBase --version 1.0.0 --summary 统计拖入或手动输入的文字，仅保留字符数 \
        -o "$stage/字符统计.notchplugin" "${sample[@]}"
    printf 'int unrelated(void) { return 1; }\n' | xcrun clang -target arm64-apple-macos14.0 \
        -x c - -dynamiclib -o "$stage/unrelated.dylib"
    codesign --force --sign - --timestamp=none "$stage/unrelated.dylib"
    "$stage/native-checks" "$stage"
fi
