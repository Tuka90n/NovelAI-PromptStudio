#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.5"
rm -rf build packages Payload
mkdir -p packages
# アイコン: Assets.xcassets/AppIcon.appiconset/icon-1024.png が無い場合
# （バイナリをpushできないため）base64テキストから復元する。
if [ ! -f Assets.xcassets/AppIcon.appiconset/icon-1024.png ]; then
  mkdir -p Assets.xcassets/AppIcon.appiconset
  base64 -D -i AppIcon-1024.png.b64 -o Assets.xcassets/AppIcon.appiconset/icon-1024.png 2>/dev/null || \
  base64 -d AppIcon-1024.png.b64 > Assets.xcassets/AppIcon.appiconset/icon-1024.png
fi
set +e
xcodebuild -project Noa.xcodeproj -scheme Noa \
  -configuration Release -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build > build.log 2>&1
STATUS=$?
set -e
if [ $STATUS -ne 0 ]; then
  grep -E "error:|Undefined symbols|ld:|clang: error" build.log | head -n 60 | while IFS= read -r line; do
    echo "::error::$line"
  done
  tail -n 40 build.log
  exit $STATUS
fi
APP="build/Build/Products/Release-iphoneos/Noa.app"
test -d "$APP"
# Ad-hoc fake-sign with no entitlements (plain IPA; no TrollStore/private entitlements)
ldid -S "$APP/Noa"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr "packages/Noa_${VERSION}.ipa" Payload
rm -rf Payload
ls -lh packages/
