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

# 个人构建同时有应用内别名和外部模块的公开声明，验证二者的访问级别兼容。
swiftc "${target[@]}" -typecheck -I "$stage" "${sample[@]}" \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings}.swift

# 单目标测试不会额外链接编译好的 SDK。
swiftc "${target[@]}" -typecheck "${sdk[@]}" "${sample[@]}" \
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings}.swift
