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
DEPS_URL="https://github.com/mrkai77/DynamicNotchKit.git"

OUT_DIR="$ROOT/build"
LOCAL_BUILD=0
if [[ "$#" -eq 1 && "$1" == "--local" ]]; then
    LOCAL_BUILD=1
    if [[ ! -f "$ROOT/LocalModules/Sources/LocalModules.swift" ]]; then
        echo "缺少 LocalModules/Sources/LocalModules.swift，接入步骤见 docs/MODULES.md。" >&2
        exit 1
    fi
    OUT_DIR="$OUT_DIR/local"
elif [[ "$#" -ne 0 ]]; then
    echo "用法：./scripts/build_app.sh [--local]" >&2
    exit 2
fi
mkdir -p "$OUT_DIR"
STAGING="$(mktemp -d "$OUT_DIR/.notchbase.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/$APP_NAME.app"
WORK_DIR="$OUT_DIR/work"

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
    cp "$ROOT/.build/release/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME" || return 1

    local license="$ROOT/.build/checkouts/$DEPS_NAME/LICENSE"
    if [ -f "$license" ]; then
        cp "$license" "$APP/Contents/Resources/$DEPS_NAME-LICENSE.txt"
    fi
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
PY
}

build_with_swiftc() {
    echo "==> swiftc 兜底构建"
    local deps="$ROOT/.deps/$DEPS_NAME-$DEPS_VERSION"
    if [ ! -d "$deps" ]; then
        echo "==> 拉取 $DEPS_NAME $DEPS_VERSION"
        mkdir -p "$ROOT/.deps"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$DEPS_VERSION" "$DEPS_URL" "$deps"
    fi
    # 不修改 SwiftPM 的源码和本地依赖缓存。
    mkdir -p "$STAGING/dependency"
    cp -R "$deps/Sources" "$STAGING/dependency/"
    apply_compat_patches "$STAGING/dependency"

    rm -rf "$WORK_DIR"
    mkdir -p "$WORK_DIR"

    collect_sources "$STAGING/dependency/Sources/$DEPS_NAME"
    swiftc -wmo -O -swift-version 6 -target "$TARGET" \
        -module-name "$DEPS_NAME" \
        -emit-module -emit-module-path "$WORK_DIR/$DEPS_NAME.swiftmodule" \
        -emit-object -o "$WORK_DIR/$DEPS_NAME.o" \
        "${SOURCES[@]}"
    libtool -static -o "$WORK_DIR/lib$DEPS_NAME.a" "$WORK_DIR/$DEPS_NAME.o"

    collect_sources "$ROOT/Sources/$APP_NAME"
    if [[ "$LOCAL_BUILD" == 1 ]]; then
        local -a app_sources=("${SOURCES[@]}")
        collect_sources "$ROOT/LocalModules/Sources"
        SOURCES=(-D NOTCHBASE_LOCAL "${app_sources[@]}" "${SOURCES[@]}")
    fi
    swiftc -O -swift-version 6 -target "$TARGET" \
        -I "$WORK_DIR" -L "$WORK_DIR" -l"$DEPS_NAME" \
        "${SOURCES[@]}" \
        -o "$APP/Contents/MacOS/$APP_NAME"

    cp "$deps/LICENSE" "$APP/Contents/Resources/$DEPS_NAME-LICENSE.txt"
}

# --- 组装 .app ---
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/App/NotchBase.icns" "$APP/Contents/Resources/NotchBase.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 仅安装 Command Line Tools 的环境中直接用 swiftc，避免运行损坏的 SwiftPM。
if [[ "$LOCAL_BUILD" == 1 ]]; then
    # 本机模块始终从独立目录编译，避免与 SwiftPM 的公开目标混用。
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
echo "已构建: $OUT_DIR/$APP_NAME.app"
echo "已打包: $OUT_DIR/$APP_NAME.zip"
