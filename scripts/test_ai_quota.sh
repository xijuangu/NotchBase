#!/bin/bash
# 默认使用合成服务和隔离偏好。真实账户只在显式选择时查询一次。
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.deps/aiquota-swift-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
stage="$(mktemp -d "$PWD/.deps/aiquota.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
shopt -s nullglob
swiftc -swift-version 6 -parse-as-library -whole-module-optimization -target "$(uname -m)-apple-macos14.0" \
    SDK/Sources/NotchBaseSDK/*.swift Sources/NotchBase/AIQuota/*.swift \
    Tests/AIQuotaChecks.swift -o "$stage/checks"
"$stage/checks" "$@"
