#!/bin/bash
# Build the same card as a standalone module using the public Mac SDK.
set -euo pipefail
cd "$(dirname "$0")/.."
kit="${1:-SDK}"
version=$(python3 -c 'import json; print(json.load(open("windows/Modules/AIQuota/module.json"))["version"])')
name="NotchBase-AIQuota-v$version-macOS-arm64.notchplugin"
mkdir -p build/release
"$kit/build_plugin.sh" --type AIQuotaModule --id dev.notchbase.ai-quota \
    --title 'AI 额度' --summary '查看账户余额、剩余用量和重置时间' \
    --author NotchBase --version "$version" --minimum-host-version 2.6.0 \
    --capability actions --capability compactNotices --capability moduleLayout \
    --output "build/release/$name" Sources/NotchBase/AIQuota/*.swift
(cd build/release && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
if [[ -n ${2:-} ]]; then cp "build/release/$name" "$2"; fi
