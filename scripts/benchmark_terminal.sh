#!/bin/bash
# 复用已构建的 SwiftTerm，探针本身不创建窗口或子进程会话。
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$PWD/build/perf/terminal"
mkdir -p "$dir"/{home,tmp,cache}
export HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" TMPDIR="$dir/tmp" CLANG_MODULE_CACHE_PATH="$dir/cache"
./scripts/build_terminal.sh
swiftc -O -swift-version 6 -target "$(uname -m)-apple-macos14.0" -parse-as-library \
    -I build/terminal build/terminal/SwiftTerm.o Sources/NotchBase/Extras/TerminalMarks.swift \
    Tests/TerminalPerformance.swift -o "$dir/probe"
"$dir/probe"
