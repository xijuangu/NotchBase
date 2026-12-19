#!/bin/bash
# 仅为 swiftc 路径构建终端库。上游的构建插件负责版本常量，此处从固定 tag 直接生成。
set -euo pipefail
cd "$(dirname "$0")/.."
target="$(uname -m)-apple-macos14.0"
rev=222bb3b8dfeeb64ebc37873f5564e5fd241fcbb5
src=".deps/SwiftTerm-1.21.0"
if [[ ! -d "$src" ]]; then
    mkdir -p .deps
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch v1.21.0 \
        https://github.com/migueldeicaza/SwiftTerm.git "$src"
fi
[[ "$(git -C "$src" rev-parse HEAD)" == "$rev" ]] || { echo "请检查 SwiftTerm 源码版本" >&2; exit 1; }
mkdir -p build/terminal
out="$PWD/build/terminal"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/module-cache}"
key="$( { echo "$target $rev"; swiftc --version 2>&1; xcrun --show-sdk-path; cat scripts/build_terminal.sh; } | shasum -a 256 )"
if [[ -f "$out/key" && "$(cat "$out/key")" == "$key" && -s "$out/SwiftTerm.o" && -s "$out/SwiftTerm.swiftmodule" ]]; then
    exit 0
fi
tmp="$(mktemp -d "$out/.compile.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
git -C "$src" archive HEAD Sources/SwiftTerm LICENSE | tar -xf - -C "$tmp"
cat > "$tmp/SwiftTermBuildInfo.swift" <<'SWIFT'
public enum SwiftTermBuildInfo {
    public static let branch: String? = nil
    public static let tag: String? = "v1.21.0"
    public static let version = "v1.21.0"
}
SWIFT
sources=()
while IFS= read -r -d '' f; do sources+=("$f"); done < <(find "$tmp" -name '*.swift' -print0)
swiftc -swift-version 5 -target "$target" -O -wmo -suppress-warnings -parse-as-library \
    -module-name SwiftTerm -emit-module -emit-module-path "$tmp/SwiftTerm.swiftmodule" \
    -emit-object -o "$tmp/SwiftTerm.o" "${sources[@]}"
mv "$tmp"/SwiftTerm.{swiftmodule,o} "$out/"
printf '%s\n' "$key" > "$out/key"
