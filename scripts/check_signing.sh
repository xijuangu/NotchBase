#!/bin/bash
# 只读预检。正式打包时复用相同的选择结果，不读取或输出公证凭据。
set -euo pipefail

notchbase_check_signing() {
    local ready=1 identities line count=0 matches=0 wanted="${NOTCHBASE_SIGN_IDENTITY:-}"
    local pattern='^[[:space:]]*[0-9]+\)[[:space:]]+([[:xdigit:]]{40})[[:space:]]+"(Developer ID Application: .+)"[[:space:]]*$'
    NOTCHBASE_NOTARY_PROFILE="${NOTCHBASE_NOTARY_PROFILE:-NotchBase-notary}"
    NOTCHBASE_SIGN_HASH=""

    if ! command -v codesign >/dev/null || ! xcrun --find notarytool >/dev/null 2>&1 ||
        ! xcrun --find stapler >/dev/null 2>&1; then
        echo "未找到完整的签名和公证工具。请检查 Xcode 和命令行工具路径。" >&2
        ready=0
    fi
    if ! identities="$(security find-identity -v -p codesigning 2>/dev/null)"; then
        echo "无法读取本机签名身份。请检查登录钥匙串是否可用。" >&2
        return 1
    fi
    if [[ "$wanted" =~ ^[[:xdigit:]]{40}$ ]]; then
        wanted="$(printf '%s' "$wanted" | tr 'a-f' 'A-F')"
    fi
    while IFS= read -r line; do
        [[ "$line" =~ $pattern ]] || continue
        count=$((count + 1))
        if [[ -z "$wanted" || "$wanted" == "${BASH_REMATCH[2]}" || "$wanted" == "${BASH_REMATCH[1]}" ]]; then
            matches=$((matches + 1))
            NOTCHBASE_SIGN_HASH="${BASH_REMATCH[1]}"
        fi
    done <<< "$identities"
    echo "有效的 Developer ID Application 签名身份共 $count 个。"
    if [[ "$count" == 0 ]]; then
        echo "请先确认已加入 Apple Developer Program，再创建或导入带私钥的 Developer ID Application 证书。" >&2
        return 1
    elif [[ "$matches" == 0 ]]; then
        echo "NOTCHBASE_SIGN_IDENTITY 未匹配有效身份。请核对证书全名或 SHA-1 指纹。" >&2
        return 1
    elif [[ "$matches" != 1 ]]; then
        echo "请用 NOTCHBASE_SIGN_IDENTITY 指定证书全名。同名时请用 40 位 SHA-1 指纹。" >&2
        return 1
    fi
    [[ "$ready" == 1 ]]
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    [[ "$#" == 0 ]] || { echo "用法：./scripts/check_signing.sh" >&2; exit 2; }
    notchbase_check_signing
    echo "本机工具和签名身份已就绪。预检不会验证公证凭据或向 Apple 提交文件。"
    if [[ "$NOTCHBASE_NOTARY_PROFILE" == NotchBase-notary ]]; then
        echo "若尚未保存公证凭据，请在终端运行 xcrun notarytool store-credentials NotchBase-notary"
    fi
    echo "标准版离线检查通过后，运行 ./scripts/package_release.sh --notarize 提交公证。"
fi
