#!/bin/bash
# 可选模块集成测试。--terminal 会额外用专用的本地 zsh 会话验证 PTY。
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --terminal ) ]]; then
    echo "用法 ./scripts/test_extras.sh [--terminal]" >&2
    exit 2
fi
mkdir -p build/checks
stage="$(mktemp -d "$PWD/build/checks/extras.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/checks/cache}"
./scripts/build_terminal.sh
mkdir -p "$stage"/{home,tmp}
export HOME="$stage/home" CFFIXED_USER_HOME="$stage/home" TMPDIR="$stage/tmp"
common=(-swift-version 6 -target "$(uname -m)-apple-macos14.0" -parse-as-library
    -I build/terminal build/terminal/SwiftTerm.o
    SDK/Sources/NotchBaseSDK/*.swift
    Sources/NotchBase/Modules/{NotchModule,ModuleSettings}.swift
    Sources/NotchBase/Core/{IslandMotion,PanelSession}.swift
    Sources/NotchBase/UI/{IconButton,NotchButton,PreferenceControls}.swift)
swiftc "${common[@]}" Sources/NotchBase/Modules/{ModuleRegistry,ModuleRuntime,PageLayout}.swift \
    Sources/NotchBase/Extras/*.swift Sources/NotchBase/BuiltIn/*.swift \
    Sources/NotchBase/Core/{Log,FileTransfer}.swift Sources/NotchBase/UI/FileDragHandle.swift \
    Tests/ExtraChecks.swift -o "$stage/extras"
"$stage/extras"
if [[ "${1:-}" == --terminal ]]; then
    swiftc "${common[@]}" Sources/NotchBase/Extras/TerminalPaths.swift \
        Tests/TerminalPathChecks.swift -o "$stage/paths"
    "$stage/paths"
    swiftc "${common[@]}" Sources/NotchBase/Extras/Terminal{Paths,Editor}.swift \
        Tests/TerminalEditorChecks.swift -o "$stage/editors"
    "$stage/editors"
    swiftc "${common[@]}" Sources/NotchBase/Extras/TerminalMarks.swift \
        Tests/TerminalMarkChecks.swift -o "$stage/marks"
    "$stage/marks"
    swiftc "${common[@]}" Sources/NotchBase/Extras/Terminal{Marks,Blocks}.swift \
        Tests/TerminalBlockChecks.swift -o "$stage/blocks"
    "$stage/blocks"
    swiftc "${common[@]}" Sources/NotchBase/Extras/TerminalDrop.swift \
        Tests/{TestDrag,TerminalDropChecks}.swift -o "$stage/drop"
    "$stage/drop"
    swiftc "${common[@]}" Sources/NotchBase/Extras/TerminalActivity.swift \
        Tests/TerminalActivityChecks.swift -o "$stage/activity"
    "$stage/activity"
    swiftc "${common[@]}" Sources/NotchBase/Extras/Terminal*.swift \
        Sources/NotchBase/{Modules/ModuleRuntime,Modules/ModuleRegistry,App/ModuleEditor}.swift \
        Tests/TerminalChecks.swift -o "$stage/terminal"
    "$stage/terminal"
    swiftc "${common[@]}" Sources/NotchBase/Extras/Terminal*.swift \
        Sources/NotchBase/{Modules/ModuleRuntime,Modules/ModuleRegistry,App/ModuleEditor}.swift \
        Tests/{TestDrag,TerminalFileIntegration}.swift -o "$stage/terminal-files"
    "$stage/terminal-files"
    swiftc "${common[@]}" Sources/NotchBase/Extras/Terminal*.swift \
        Sources/NotchBase/{Modules/ModuleRuntime,Modules/ModuleRegistry,App/ModuleEditor}.swift \
        Tests/TerminalWorkflowChecks.swift -o "$stage/workflows"
    "$stage/workflows"
fi
