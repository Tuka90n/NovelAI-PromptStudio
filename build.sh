#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.0"
rm -rf build packages Payload
mkdir -p packages
# tags.json.gz is stored as base64 text parts (snapshot push is text-only)
if [ ! -f Resources/tags.json.gz ]; then cat Resources/tags.b64.part-* | base64 -d > Resources/tags.json.gz; fi
set +e
xcodebuild -project PromptStudio.xcodeproj -scheme PromptStudio \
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
APP="build/Build/Products/Release-iphoneos/PromptStudio.app"
test -d "$APP"
# Placeholder icon if none bundled (binary assets are not pushed via snapshot)
if [ ! -f "$APP/AppIcon60x60@2x.png" ]; then
  python3 - <<'PY'
import struct, zlib
def png(path, size):
    raw = b"".join(b"\x00" + bytes([40, 40, 90, 255]) * size for _ in range(size))
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    data = (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    open(path, "wb").write(data)
import os
app = "build/Build/Products/Release-iphoneos/PromptStudio.app"
png(os.path.join(app, "AppIcon60x60@2x.png"), 120)
png(os.path.join(app, "AppIcon76x76@2x~ipad.png"), 152)
PY
fi
# Ad-hoc fake-sign with no entitlements (plain IPA; no TrollStore/private entitlements)
ldid -S "$APP/PromptStudio"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr "packages/PromptStudio_${VERSION}.ipa" Payload
rm -rf Payload
ls -lh packages/

# --- DotsWrapper (dots/): iOS17 wrapper, built by the same workflow ---
if [ -d dots ]; then
  set +e
  bash ./dots/build.sh
  DOTS_STATUS=$?
  set -e
  if [ $DOTS_STATUS -ne 0 ]; then
    echo "::error::DotsWrapper build failed (exit $DOTS_STATUS)"
    if [ -f dots/build.log ]; then cp dots/build.log build.log; fi
    exit $DOTS_STATUS
  fi
  cp dots/packages/DotsWrapper_1.0.0.ipa packages/
  ls -lh packages/
fi

# --- Noa (noa/): iOS17 wrapper, built by the same workflow ---
if [ -d noa ]; then
  set +e
  bash ./noa/build.sh
  NOA_STATUS=$?
  set -e
  if [ $NOA_STATUS -ne 0 ]; then
    # Noa側の失敗でDotsWrapperのartifactまで止めない（失敗はannotationで明示）
    echo "::error::Noa build failed (exit $NOA_STATUS) - continuing so other IPAs still upload"
    if [ -f noa/build.log ]; then cp noa/build.log build.log; fi
  elif [ -f noa/packages/Noa_1.0.2.ipa ]; then
    cp noa/packages/Noa_1.0.2.ipa packages/
  fi
  ls -lh packages/
fi
