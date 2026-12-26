#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.6"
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
# アイコン古典方式: PNGをバンドル直下に置く（Assets.carが実機で読めない対策）。
# Icons/ に実PNGがあればコピー、無ければ1024px原本からsipsで各サイズ生成。
ICON_SRC="Assets.xcassets/AppIcon.appiconset/icon-1024.png"
for spec in "AppIcon60x60@2x.png 120" "AppIcon60x60@3x.png 180" \
            "AppIcon76x76@2x.png 152" "AppIcon83.5x83.5@2x.png 167" \
            "AppIcon1024x1024.png 1024"; do
  set -- $spec
  if [ -f "Icons/$1" ]; then
    cp "Icons/$1" "$APP/$1"
  else
    sips -z "$2" "$2" "$ICON_SRC" --out "$APP/$1" >/dev/null
  fi
done
ls -lh "$APP"/AppIcon*.png
# Info.plistにCFBundleIconFilesを確実に残す（actoolの書き換え対策）
PB=/usr/libexec/PlistBuddy
for key in CFBundleIcons "CFBundleIcons~ipad"; do
  $PB -c "Delete :$key" "$APP/Info.plist" 2>/dev/null || true
  $PB -c "Add :$key dict" "$APP/Info.plist"
  $PB -c "Add :$key:CFBundlePrimaryIcon dict" "$APP/Info.plist"
  $PB -c "Add :$key:CFBundlePrimaryIcon:CFBundleIconName string AppIcon" "$APP/Info.plist"
  $PB -c "Add :$key:CFBundlePrimaryIcon:CFBundleIconFiles array" "$APP/Info.plist"
  i=0
  for f in AppIcon60x60 AppIcon76x76 AppIcon83.5x83.5 AppIcon1024x1024; do
    $PB -c "Add :$key:CFBundlePrimaryIcon:CFBundleIconFiles:$i string $f" "$APP/Info.plist"
    i=$((i+1))
  done
done
# Ad-hoc fake-sign with no entitlements (plain IPA; no TrollStore/private entitlements)
ldid -S "$APP/Noa"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr "packages/Noa_${VERSION}.ipa" Payload
rm -rf Payload
ls -lh packages/
