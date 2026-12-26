#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.2"
rm -rf build packages Payload
mkdir -p packages
set +e
xcodebuild -project DotsWrapper.xcodeproj -scheme DotsWrapper \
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
APP="build/Build/Products/Release-iphoneos/DotsWrapper.app"
test -d "$APP"
# アイコンはビルド時生成（バイナリをpushしないため）。
# 黒背景 + ドットの格子の図形をピクセル描画する（公式ロゴの複製ではない）。
python3 - <<'PY'
import math, os, struct, zlib

def chunk(t, d):
    c = struct.pack(">I", len(d)) + t + d
    return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)

def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

def render(size):
    bg = (16, 16, 16)
    dot = (236, 236, 236)
    accent = (16, 163, 127)
    rows = []
    centers = [(0.30 + 0.20 * i, 0.30 + 0.20 * j) for j in range(3) for i in range(3)]
    for y in range(size):
        row = bytearray(b"\x00")
        v = y / max(size - 1, 1)
        for x in range(size):
            u = x / max(size - 1, 1)
            r, g, b = bg
            for idx, (cx, cy) in enumerate(centers):
                d = math.hypot(u - cx, v - cy)
                if d < 0.062:
                    edge = max(0.0, min(1.0, (0.062 - d) / 0.008))
                    col = accent if idx == 4 else dot
                    r, g, b = lerp((r, g, b), col, edge)
            row += bytes((r, g, b, 255))
        rows.append(bytes(row))
    raw = b"".join(rows)
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

app = "build/Build/Products/Release-iphoneos/DotsWrapper.app"
for name, size in [("AppIcon60x60@2x.png", 120), ("AppIcon60x60@3x.png", 180),
                   ("AppIcon76x76@2x~ipad.png", 152), ("AppIcon83.5x83.5@2x~ipad.png", 167)]:
    with open(os.path.join(app, name), "wb") as f:
        f.write(render(size))
print("icons generated")
PY
# Ad-hoc fake-sign with no entitlements (plain IPA; no TrollStore/private entitlements)
ldid -S "$APP/DotsWrapper"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr "packages/DotsWrapper_${VERSION}.ipa" Payload
rm -rf Payload
ls -lh packages/
