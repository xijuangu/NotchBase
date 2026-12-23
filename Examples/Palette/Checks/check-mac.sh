#!/bin/bash
# From either the repository or the extracted example. Uses temporary settings and an in-memory clipboard.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=Kit/macOS
if [[ ! -d "$sdk" ]]; then sdk=../../SDK; fi
test -f "$sdk/Sources/NotchBaseSDK/ModuleAPI.swift" || { echo "请将开发包放到 Kit 目录"; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
work="$(cd "$work" && pwd -P)"
export TIDE_FIXTURE_DIR="$work"
swift=(xcrun swiftc -swift-version 6 -target arm64-apple-macos14.0 -O -wmo -parse-as-library)
"${swift[@]}" -emit-module -module-name NotchBaseSDK -emit-module-path "$work/NotchBaseSDK.swiftmodule" \
    -emit-object -o "$work/sdk.o" "$sdk"/Sources/NotchBaseSDK/*.swift
"${swift[@]}" -I "$work" "$work/sdk.o" macOS/Module.swift Checks/Smoke.swift -o "$work/check"
if [[ -f Tide.png ]]; then
    "$work/check" "$(pwd -P)/Tide.png"
else
    "$work/check"
fi
