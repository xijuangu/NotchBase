#!/bin/bash
# 无参数只执行离线封装。仅显式 --notarize 分支联系 Apple，且始终在临时副本签名。
set -euo pipefail
cd "$(dirname "$0")/.."

kind=adhoc
if [[ "$#" == 1 && "$1" == --notarize ]]; then
    kind=notarized
    : "${NOTCHBASE_SIGN_IDENTITY:?请指定 Developer ID Application 签名身份}"
    : "${NOTCHBASE_NOTARY_PROFILE:?请指定已存在的 notarytool 凭据名称}"
    [[ "$NOTCHBASE_SIGN_IDENTITY" == "Developer ID Application: "* ]] || {
        echo "需要完整的 Developer ID Application 证书名称" >&2
        exit 1
    }
elif [[ "$#" != 0 ]]; then
    echo "用法：./scripts/package_release.sh [--notarize]" >&2
    exit 2
fi

app=build/NotchBase.app
python3 scripts/build_manifest.py --verify "$app"
codesign --verify --deep --strict "$app"
version="$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
arch="$(lipo -archs "$app/Contents/MacOS/NotchBase")"
case "$arch" in
    arm64|x86_64) ;;
    *) echo "只支持当前构建脚本生成的单架构应用" >&2; exit 1 ;;
esac

base="NotchBase-v$version-macOS-$arch-$kind"
stage="$(mktemp -d "$PWD/build/.release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/$base" build/release
copy="$stage/$base/NotchBase.app"
ditto --norsrc --noextattr --noacl "$app" "$copy"
cp LICENSE NOTICE THIRD_PARTY_NOTICES.txt "$stage/$base/"
if [[ "$kind" == notarized ]]; then
    codesign --force --options runtime --timestamp --entitlements App/NotchBase.entitlements \
        --sign "$NOTCHBASE_SIGN_IDENTITY" "$copy"
    python3 scripts/verify_entitlements.py "$copy"
    codesign --verify --deep --strict "$copy"
    ditto -c -k --keepParent "$copy" "$stage/submit.zip"
    xcrun notarytool submit "$stage/submit.zip" --keychain-profile "$NOTCHBASE_NOTARY_PROFILE" \
        --wait --output-format plist > "$stage/notary.plist"
    [[ "$(plutil -extract status raw "$stage/notary.plist")" == Accepted ]] || {
        echo "公证未通过，请查看此次提交记录" >&2
        plutil -p "$stage/notary.plist" >&2
        exit 1
    }
    xcrun stapler staple "$copy"
    xcrun stapler validate "$copy"
else
    # 先完整读取 codesign，避免 grep 提前退出令 pipefail 收到 SIGPIPE。
    signature="$(codesign -dv --verbose=2 "$copy" 2>&1)"
    grep -Fxq 'Signature=adhoc' <<< "$signature" || {
        echo "本地打包只接受临时签名，请使用构建脚本重新生成标准版" >&2
        exit 1
    }
fi

(
    cd "$stage"
    zip -q -X -r -y "$base.zip" "$base" -x '*/.DS_Store' '*/._*'
    shasum -a 256 "$base.zip" > "$base.zip.sha256"
    shasum -a 256 -c "$base.zip.sha256"
    ditto -x -k "$base.zip" check
    codesign --verify --deep --strict "check/$base/NotchBase.app"
    diff -rq "$base" "check/$base"
    if [[ "$kind" == notarized ]]; then
        xcrun stapler validate "check/$base/NotchBase.app"
        spctl --assess --type execute "check/$base/NotchBase.app"
    fi
)
python3 scripts/build_manifest.py --verify "$stage/check/$base/NotchBase.app"
mv "$stage/$base.zip" "$stage/$base.zip.sha256" build/release/
echo "已生成 build/release/$base.zip 和 .sha256 校验文件"
