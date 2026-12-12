#!/bin/bash
# ═══════════════════════════════════════════════════════════
#  inject.sh — يحقن الدايلب في IPA ويعيد التوقيع
#
#  الاستخدام:
#     ./inject.sh app.ipa GeniusHack.dylib out.ipa [entitlements.plist]
#
#  يحتاج: unzip, zip, insert_dylib, ldid
#  (كلها موجودة إذا عندك Theos، أو نزّلها: brew install ldid)
#
#  ملاحظة: لو بتحقن بـ ESign / TrollStore / Sideloadly،
#          ما تحتاج هذا السكربت — فيهم خيار "add dylib" مباشرة.
# ═══════════════════════════════════════════════════════════
set -e

IPA="$1"
DYLIB="$2"
OUT="$3"
ENT="$4"

if [ -z "$IPA" ] || [ -z "$DYLIB" ] || [ -z "$OUT" ]; then
  echo "الاستخدام: ./inject.sh app.ipa GeniusHack.dylib out.ipa [entitlements.plist]"
  exit 1
fi

DYLIB_NAME="$(basename "$DYLIB")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "▶ فك الضغط ..."
unzip -qo "$IPA" -d "$WORK"

APP=$(ls -d "$WORK"/Payload/*.app 2>/dev/null | head -1)
if [ -z "$APP" ]; then
  echo "✗ ما لقيت Payload/*.app داخل الـ IPA"
  exit 1
fi

EXEC_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist" 2>/dev/null || basename "$APP" .app)
EXEC="$APP/$EXEC_NAME"

if [ ! -f "$EXEC" ]; then
  echo "✗ ما لقيت الملف التنفيذي: $EXEC"
  exit 1
fi

echo "▶ نسخ الدايلب ..."
mkdir -p "$APP/Frameworks"
cp "$DYLIB" "$APP/Frameworks/$DYLIB_NAME"

if command -v insert_dylib >/dev/null 2>&1; then
  echo "▶ حقن أمر التحميل ..."
  insert_dylib --inplace --strip-codesig --all-yes \
    "@executable_path/Frameworks/$DYLIB_NAME" "$EXEC" || {
      echo "! insert_dylib فشل — شكل الملف التنفيذي مقفول (encrypted)"
      echo "  لازم أول تفك تشفير الـ IPA (بأداة فك تشفير) بعدين تعيد المحاولة."
      exit 1
    }
else
  echo "✗ insert_dylib غير مثبت — brew install insert_dylib"
  exit 1
fi

echo "▶ إعادة التوقيع ..."
if command -v ldid >/dev/null 2>&1; then
  ldid -S "$APP/Frameworks/$DYLIB_NAME"
  if [ -n "$ENT" ] && [ -f "$ENT" ]; then
    ldid -S"$ENT" "$EXEC"
  else
    ldid -S "$EXEC"
  fi
  echo "✓ ldid"
else
  codesign -f -s - "$APP/Frameworks/$DYLIB_NAME" 2>/dev/null || true
  codesign -f -s - "$EXEC" 2>/dev/null || true
  echo "✓ codesign ad-hoc (ESign بيعيد التوقيع بشهادتك بعدين)"
fi

echo "▶ تجميع IPA ..."
( cd "$WORK" && zip -qry "$OUT" Payload )

rm -f "$DYLIB_NAME" 2>/dev/null || true
echo
echo "════════════════════════════════════════"
ls -lh "$OUT"
echo "✓ جاهز — ثبّته بـ TrollStore أو ESign أو Sideloadly"
echo "════════════════════════════════════════"
