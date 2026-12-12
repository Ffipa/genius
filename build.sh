#!/bin/bash
# ═══════════════════════════════════════════════════════════
#  build.sh — يبني GeniusHack.dylib (يشتغل على Mac فقط)
#
#  الاستخدام:   chmod +x build.sh && ./build.sh
#  الناتج:      GeniusHack.dylib  (arm64 + arm64e)
# ═══════════════════════════════════════════════════════════
set -e

cd "$(dirname "$0")"

SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)
if [ -z "$SDK" ]; then
  echo "✗ ما لقيت iOS SDK. لازم Xcode مثبّت (xcode-select --install)."
  exit 1
fi

echo "▶ SDK: $SDK"

MIN=13.0
OUT=GeniusHack.dylib
SRC=GeniusHack.m

COMMON=(
  -dynamiclib
  -fobjc-arc
  -O2
  -miphoneos-version-min=$MIN
  -isysroot "$SDK"
  -framework UIKit
  -framework Foundation
  -framework QuartzCore
  -framework CoreGraphics
  -install_name @executable_path/Frameworks/GeniusHack.dylib
)

rm -f "$OUT"

echo "▶ بناء arm64 + arm64e ..."
if clang "${COMMON[@]}" -arch arm64 -arch arm64e "$SRC" -o "$OUT" 2>/tmp/gh_build_err.txt; then
  echo "✓ arm64 + arm64e OK"
else
  echo "! arm64e فشل، أحاول arm64 فقط ..."
  tail -5 /tmp/gh_build_err.txt || true
  clang "${COMMON[@]}" -arch arm64 "$SRC" -o "$OUT"
  echo "✓ arm64 OK"
fi

# توقيع ad-hoc (اليوزر يعيد التوقيع بعدين بـ ESign/Sideloadly)
if command -v ldid >/dev/null 2>&1; then
  ldid -S "$OUT" && echo "✓ ldid sign"
else
  codesign -f -s - "$OUT" 2>/dev/null && echo "✓ codesign ad-hoc"
fi

echo
echo "════════════════════════════════════════"
ls -lh "$OUT"
file "$OUT"
echo "════════════════════════════════════════"
echo "الخطوة الجاية:  ./inject.sh app.ipa $OUT out.ipa"
