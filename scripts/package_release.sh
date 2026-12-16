#!/bin/bash
# 对已验证的应用做发布封装，保持代码签名和应用内容不变。
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/NotchBase.app
if [[ ! -d "$app" ]]; then
    echo "请先执行 ./scripts/build_app.sh" >&2
    exit 1
fi
version="$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || ! cmp -s App/Info.plist "$app/Contents/Info.plist"; then
    echo "请检查版本号，并用当前源码重新构建应用" >&2
    exit 1
fi
codesign --verify --deep --strict "$app"
arch="$(lipo -archs "$app/Contents/MacOS/NotchBase")"
case "$arch" in
    arm64|x86_64) ;;
    *) echo "只支持当前构建脚本生成的单架构应用" >&2; exit 1 ;;
esac

base="NotchBase-v$version-macOS-$arch"
stage="$(mktemp -d "$PWD/build/.release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/$base" build/release
ditto --norsrc --noextattr --noacl "$app" "$stage/$base/NotchBase.app"
cp LICENSE NOTICE THIRD_PARTY_NOTICES.txt "$stage/$base/"
(
    cd "$stage"
    zip -q -X -r -y "$base.zip" "$base" -x '*/.DS_Store' '*/._*'
    shasum -a 256 "$base.zip" > "$base.zip.sha256"
    shasum -a 256 -c "$base.zip.sha256"
    ditto -x -k "$base.zip" check
    codesign --verify --deep --strict "check/$base/NotchBase.app"
)
diff -rq "$app" "$stage/check/$base/NotchBase.app"
mv "$stage/$base.zip" "$stage/$base.zip.sha256" build/release/
echo "已生成 build/release/$base.zip 和 .sha256 校验文件"
