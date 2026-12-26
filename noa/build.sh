#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.0"
rm -rf build packages Payload
mkdir -p packages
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
# アイコンはビルド時生成（バイナリをpushしないため）。
# 夜空グラデーション + 三日月 + 星の「ノア」らしい図形をピクセル描画する。
python3 - <<'PY'
import math, os, struct, zlib

def chunk(t, d):
    c = struct.pack(">I", len(d)) + t + d
    return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)

def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

def render(size):
    top = (24, 28, 74)       # 深い藍
    bottom = (86, 52, 130)   # 紫
    moon = (250, 232, 190)   # 月明かり
    stars = [(0.22, 0.24, 0.016), (0.78, 0.18, 0.013), (0.86, 0.42, 0.010),
             (0.16, 0.62, 0.011), (0.70, 0.80, 0.014), (0.30, 0.84, 0.009)]
    rows = []
    for y in range(size):
        row = bytearray(b"\x00")
        v = y / max(size - 1, 1)
        for x in range(size):
            u = x / max(size - 1, 1)
            r, g, b = lerp(top, bottom, (u + v) / 2)
            # 三日月: 大円からずらした小円を引く
            d_big = math.hypot(u - 0.46, v - 0.50)
            d_cut = math.hypot(u - 0.60, v - 0.42)
            if d_big < 0.27 and d_cut > 0.235:
                # 縁を少しだけなじませる
                edge = min(1.0, (0.27 - d_big) / 0.012, (d_cut - 0.235) / 0.012)
                edge = max(0.0, edge)
                r, g, b = lerp((r, g, b), moon, edge)
            for sx, sy, sr in stars:
                if math.hypot(u - sx, v - sy) < sr:
                    r, g, b = 255, 248, 220
            row += bytes((r, g, b, 255))
        rows.append(bytes(row))
    raw = b"".join(rows)
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

app = "build/Build/Products/Release-iphoneos/Noa.app"
for name, size in [("AppIcon60x60@2x.png", 120), ("AppIcon60x60@3x.png", 180),
                   ("AppIcon76x76@2x~ipad.png", 152), ("AppIcon83.5x83.5@2x~ipad.png", 167)]:
    with open(os.path.join(app, name), "wb") as f:
        f.write(render(size))
print("icons generated")
PY
# Ad-hoc fake-sign with no entitlements (plain IPA; no TrollStore/private entitlements)
ldid -S "$APP/Noa"
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr "packages/Noa_${VERSION}.ipa" Payload
rm -rf Payload
ls -lh packages/
