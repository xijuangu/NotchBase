#!/bin/bash
# 无参数只执行离线封装。仅显式 --notarize 分支联系 Apple，且始终在临时副本签名。
set -euo pipefail
cd "$(dirname "$0")/.."

kind=adhoc
if [[ "$#" == 1 && "$1" == --notarize ]]; then
    kind=notarized
    source ./scripts/check_signing.sh
    notchbase_check_signing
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
# 只分发列出的示例，放在应用旁边，供用户主动导入。
mkdir "$stage/$base/SharedCards"
for example in WorldClock Markdown NotchBase; do
    file="Examples/SharedCards/$example.notchmodule"
    [[ -f "$file" && ! -L "$file" ]] || { echo "共享卡片示例缺失或为链接" >&2; exit 1; }
    cp "$file" "$stage/$base/SharedCards/"
done
if [[ "$kind" == notarized ]]; then
    codesign --force --options runtime --timestamp --entitlements App/NotchBase.entitlements \
        --sign "$NOTCHBASE_SIGN_HASH" "$copy"
    python3 scripts/verify_entitlements.py --developer-id "$copy"
    codesign --verify --deep --strict "$copy"
    ditto -c -k --keepParent "$copy" "$stage/submit.zip"
    # 提交失败也可能返回有效的提交编号。在临时目录回收前输出编号，供查询日志。
    submit_status=0
    xcrun notarytool submit "$stage/submit.zip" --keychain-profile "$NOTCHBASE_NOTARY_PROFILE" \
        --wait --output-format plist > "$stage/notary.plist" || submit_status=$?
    if submission="$(plutil -extract id raw "$stage/notary.plist" 2>/dev/null)"; then
        echo "Apple 公证提交编号 $submission"
    fi
    if [[ "$submit_status" != 0 ]] || ! status="$(plutil -extract status raw "$stage/notary.plist" 2>/dev/null)" ||
        [[ "$status" != Accepted ]]; then
        echo "未确认公证通过。请检查公证凭据和网络，已有提交编号时可用 notarytool log 查询。" >&2
        exit 1
    fi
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
    if [[ "$kind" == notarized ]]; then
        ditto -c -k --sequesterRsrc --keepParent "$base" "$base.zip"
    else
        zip -q -X -r -y "$base.zip" "$base" -x '*/.DS_Store' '*/._*'
    fi
    shasum -a 256 "$base.zip" > "$base.zip.sha256"
    shasum -a 256 -c "$base.zip.sha256"
    ditto -x -k "$base.zip" check
    codesign --verify --deep --strict "check/$base/NotchBase.app"
    diff -rq "$base" "check/$base"
    if [[ "$kind" == notarized ]]; then
        python3 "$OLDPWD/scripts/verify_entitlements.py" --developer-id "check/$base/NotchBase.app"
        xcrun stapler validate "check/$base/NotchBase.app"
        spctl --assess --type execute "check/$base/NotchBase.app"
    fi
)
python3 scripts/build_manifest.py --verify "$stage/check/$base/NotchBase.app"
mv "$stage/$base.zip" "$stage/$base.zip.sha256" build/release/
echo "已生成 build/release/$base.zip 和 .sha256 校验文件"
