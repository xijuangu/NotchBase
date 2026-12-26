#!/bin/bash
#
# 构建 NotchBase.app（输出到 build/NotchBase.app）。
#
# 构建方式自动选择：
#   1. SwiftPM：需要 Xcode，或一套可用的 SwiftPM；
#   2. swiftc 兜底：SwiftPM 构建失败时（例如只装了 Command Line Tools，且 swift build 损坏），
#      按固定 tag 把 DynamicNotchKit 拉到 .deps/，打两个兼容补丁后编译成静态库再链接。
#      补丁原因：Command Line Tools 不带 SwiftUI 宏插件，@Entry 和 #Preview 无法编译。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="NotchBase"
MIN_MACOS="14.0"
TARGET="$(uname -m)-apple-macos${MIN_MACOS}"
DEPS_NAME="DynamicNotchKit"
DEPS_VERSION="1.1.0"
DEPS_REVISION="cd0b3e52d537db115ad3a9d89601f20e0bee8d27"
DEPS_URL="https://github.com/mrkai77/DynamicNotchKit.git"

OUT_DIR="$ROOT/build"
LOCAL_BUILD=0
CHECK_ONLY=0
if [[ "$#" -eq 1 && "$1" == "--local" ]]; then
    LOCAL_BUILD=1
    OUT_DIR="$OUT_DIR/local"
elif [[ "$#" -eq 1 && "$1" == "--check" ]]; then
    CHECK_ONLY=1
    NOTCHBASE_BUILD=swiftc
elif [[ "$#" -ne 0 ]]; then
    echo "用法 ./scripts/build_app.sh [--local | --check]" >&2
    exit 2
fi
mkdir -p "$OUT_DIR"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/build/module-cache}"
SOURCE_DIGEST="$(python3 scripts/build_manifest.py)"
STAGING="$(mktemp -d "$OUT_DIR/.notchbase.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/$APP_NAME.app"
WORK_DIR="$OUT_DIR/work"
optimization=-O
if [[ "$CHECK_ONLY" == 1 ]]; then
    # 快速验证只在临时目录编译，保留日常构建和窗口测试用的库。
    WORK_DIR="$STAGING/work"
    optimization=-Onone
fi

# Xcode 工具链优先：Command Line Tools 的 SwiftPM 可能不可用。
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

# 把目录下的 .swift 文件收集到全局数组 SOURCES。
collect_sources() {
    SOURCES=()
    while IFS= read -r -d '' file; do
        SOURCES+=("$file")
    done < <(find "$1" -name '*.swift' -print0)
}

build_with_swiftpm() {
    echo "==> SwiftPM 构建"
    local log="$OUT_DIR/swiftpm-build.log"

    # 包一层 bash：SwiftPM 崩溃时由内层 shell 报告，外层不会打印 “Abort trap”。
    bash -c 'swift build -c release --package-path "$1"; exit' _ "$ROOT" > "$log" 2>&1 || {
        tail -n 20 "$log" >&2
        return 1
    }
    if [[ "$(git -C "$ROOT/.build/checkouts/$DEPS_NAME" rev-parse HEAD)" != "$DEPS_REVISION" ]]; then
        echo "SwiftPM 使用的 $DEPS_NAME 版本与预期提交不符" >&2
        return 1
    fi
    cp "$ROOT/.build/release/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME" || return 1

    local license="$ROOT/.build/checkouts/$DEPS_NAME/LICENSE"
    cp "$license" "$APP/Contents/Resources/$DEPS_NAME-LICENSE.txt" || return 1
    BUILD_METHOD=swiftpm
}

apply_compat_patches() {
    local deps="$1"

    # @Entry 宏展开成 EnvironmentKey，这里直接写出等价实现。
    cat > "$deps/Sources/$DEPS_NAME/Utility/EnvironmentValues+Extensions.swift" <<'SWIFT'
//
//  EnvironmentValues+Extensions.swift
//  DynamicNotchKit
//
//  Created by Kai Azim on 2025-03-26.
//

import SwiftUI

// 兼容构建：Command Line Tools 不带 SwiftUIMacros 插件，
// 这里用等价的 EnvironmentKey 实现替换 @Entry 宏。
private struct NotchStyleKey: EnvironmentKey {
    static let defaultValue: DynamicNotchStyle = .auto
}

private struct NotchSectionKey: EnvironmentKey {
    static let defaultValue: DynamicNotchSection = .expanded
}

extension EnvironmentValues {
    var notchStyle: DynamicNotchStyle {
        get { self[NotchStyleKey.self] }
        set { self[NotchStyleKey.self] = newValue }
    }

    var notchSection: DynamicNotchSection {
        get { self[NotchSectionKey.self] }
        set { self[NotchSectionKey.self] = newValue }
    }
}

enum DynamicNotchSection {
    case expanded
    case compactLeading
    case compactTrailing
}
SWIFT

    # 去掉 #Preview 宏（同样依赖 SwiftUI 宏插件）。
    python3 - "$deps/Sources/$DEPS_NAME/Views/NotchShape.swift" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
source = path.read_text()
path.write_text(re.sub(r"\n#Preview \{.*?\n\}\n", "\n", source, flags=re.S))
# 底座的最低系统为 14。使用该系统提供的无参数回调。
view = path.with_name("NotchView.swift")
source = view.read_text()
for side in ("Leading", "Trailing"):
    call = ".onChange(of: dynamicNotch.disableCompact" + side + ") {"
    source = source.replace(call + " _ in", call)
view.write_text(source)
PY
}

build_with_swiftc() {
    echo "==> swiftc 兼容构建"
    local deps="$ROOT/.deps/$DEPS_NAME-$DEPS_VERSION"
    if [ ! -d "$deps" ]; then
        echo "==> 拉取 $DEPS_NAME $DEPS_VERSION"
        mkdir -p "$ROOT/.deps"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$DEPS_VERSION" "$DEPS_URL" "$deps"
    fi
    # 固定发布所用的源码，防止上游标签漂移。兼容旧版已应用过补丁的缓存。
    if [[ "$(git -C "$deps" rev-parse HEAD)" != "$DEPS_REVISION" ]]; then
        echo "DynamicNotchKit 缓存与 1.1.0 不符，请检查 .deps 目录。" >&2
        return 1
    fi
    # 不修改 SwiftPM 的源码和本地依赖缓存。
    mkdir -p "$STAGING/dependency"
    git -C "$deps" archive HEAD Sources LICENSE | tar -xf - -C "$STAGING/dependency"
    apply_compat_patches "$STAGING/dependency"

    rm -rf "$WORK_DIR"
    mkdir -p "$WORK_DIR"

    collect_sources "$STAGING/dependency/Sources/$DEPS_NAME"
    swiftc -wmo "$optimization" -swift-version 6 -target "$TARGET" \
        -module-name "$DEPS_NAME" \
        -emit-module -emit-module-path "$WORK_DIR/$DEPS_NAME.swiftmodule" \
        -emit-object -o "$WORK_DIR/$DEPS_NAME.o" \
        "${SOURCES[@]}"
    libtool -static -o "$WORK_DIR/lib$DEPS_NAME.a" "$WORK_DIR/$DEPS_NAME.o"

    # CLI 构建也链接独立 SDK，确保外部卡片和宿主使用同一份协议。
    swiftc -swift-version 6 -target "$TARGET" "$optimization" -wmo -parse-as-library \
        -module-name NotchBaseSDK -emit-module -emit-module-path "$WORK_DIR/NotchBaseSDK.swiftmodule" \
        -emit-object -o "$WORK_DIR/NotchBaseSDK.o" "$ROOT"/SDK/Sources/NotchBaseSDK/*.swift
    collect_sources "$ROOT/Sources/$APP_NAME"
    if [[ "$LOCAL_BUILD" == 1 ]]; then
        SOURCES=(-D NOTCHBASE_LOCAL "${SOURCES[@]}")
        while IFS= read -r -d '' file; do
            SOURCES+=("$file")
        done < "$STAGING/local-sources"
    fi
    swiftc "$optimization" -swift-version 6 -target "$TARGET" \
        -I "$WORK_DIR" -L "$WORK_DIR" -l"$DEPS_NAME" "$WORK_DIR/NotchBaseSDK.o" \
        -Xlinker -exported_symbol -Xlinker '_$s12NotchBaseSDK*' \
        -Xlinker -exported_symbol -Xlinker '_$s*SwiftUI*12NotchBaseSDKE*' \
        "${SOURCES[@]}" \
        -o "$APP/Contents/MacOS/$APP_NAME"

    cp "$STAGING/dependency/LICENSE" "$APP/Contents/Resources/$DEPS_NAME-LICENSE.txt"
    BUILD_METHOD=swiftc
}

# --- 组装 .app ---
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/App/NotchBase.icns" "$APP/Contents/Resources/NotchBase.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 仅安装 Command Line Tools 的环境中直接用 swiftc，避免运行损坏的 SwiftPM。
if [[ "$LOCAL_BUILD" == 1 ]]; then
    # 先校验目录并生成注册入口，出错时不启动编译或改动已有个人版。
    python3 scripts/local_cards.py "$STAGING"
    plutil -insert NotchBaseLocalBuild -bool true "$APP/Contents/Info.plist"
    NOTCHBASE_BUILD=swiftc
fi
case "${NOTCHBASE_BUILD:-auto}" in
    swiftc) build_with_swiftc ;;
    swiftpm) build_with_swiftpm ;;
    auto)
        if [ -d "${DEVELOPER_DIR:-$(xcode-select -p)}/Platforms/MacOSX.platform" ]; then
            build_with_swiftpm || build_with_swiftc
        else
            build_with_swiftc
        fi
        ;;
    *) echo "NOTCHBASE_BUILD 只支持 auto、swiftc、swiftpm" >&2; exit 2 ;;
esac

if [[ "$SOURCE_DIGEST" != "$(python3 scripts/build_manifest.py)" ]]; then
    echo "构建中途源码发生了变化，请重试" >&2
    exit 1
fi
if [[ "$CHECK_ONLY" == 1 ]]; then
    echo "标准版编译和链接通过"
    exit 0
fi
printf '%s\n' "$SOURCE_DIGEST" > "$APP/Contents/Resources/Source.sha256"
# 归档、直接拷贝应用时始终保留许可。
cp "$ROOT"/{LICENSE,NOTICE,THIRD_PARTY_NOTICES.txt} "$APP/Contents/Resources/"
test -s "$APP/Contents/Resources/$DEPS_NAME-LICENSE.txt"

# --- 签名（本机自用：ad-hoc 签名，不需要开发者证书）---
codesign --force --sign - --timestamp=none "$APP" >/dev/null
codesign --verify --deep --strict "$APP"

# 成功后再发布，保留最近一次成功构建直到新包通过验证。
ditto -c -k --sequesterRsrc --keepParent "$APP" "$STAGING/$APP_NAME.zip"
if [ -e "$OUT_DIR/$APP_NAME.app" ]; then
    mv "$OUT_DIR/$APP_NAME.app" "$STAGING/previous.app"
fi
if ! mv "$APP" "$OUT_DIR/$APP_NAME.app"; then
    [ ! -e "$STAGING/previous.app" ] || mv "$STAGING/previous.app" "$OUT_DIR/$APP_NAME.app"
    exit 1
fi
mv "$STAGING/$APP_NAME.zip" "$OUT_DIR/$APP_NAME.zip"
printf '%s\n' "$BUILD_METHOD" > "$OUT_DIR/build-method"
echo "已构建: $OUT_DIR/$APP_NAME.app"
echo "已打包: $OUT_DIR/$APP_NAME.zip"
