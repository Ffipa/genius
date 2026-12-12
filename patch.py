#!/usr/bin/env python3
# ═══════════════════════════════════════════════════════════
#  patch.py — تبديل نص داخل دايلب جاهز (بايت ببايت)
#
#  python3 patch.py old.dylib "cracked by X" "cracked by YOU"
#  python3 patch.py old.dylib --scan        # يعرض كل النصوص القابلة للتبديل
#
#  شروط:  النص الجديد ≤ طول القديم (وإلا تنكسر إزاحات الملف)
#  بعد التبديل لازم تعيد التوقيع:  ldid -S old.dylib
#  لو الملف fat:  lipo -thin arm64 old.dylib -output arm64.dylib  ثم باتش كل شريحة
# ═══════════════════════════════════════════════════════════
import sys
import re
import subprocess

MIN_LEN = 4


def strings_of(path, minlen=MIN_LEN):
    try:
        raw = subprocess.run(
            ["strings", "-a", "-n", str(minlen), path],
            capture_output=True, text=True, timeout=60
        ).stdout
    except Exception as e:
        sys.exit(f"strings فشل: {e}")
    out, seen = [], set()
    for line in raw.splitlines():
        s = line.strip()
        if not s or s in seen:
            continue
        seen.add(s)
        out.append(s)
    return out


def looks_interesting(s):
    low = s.lower()
    keys = ("crack", "mod ", "modded", "hack", "t.me", "telegram", "@",
            "premium", "unlock", "watermark", "نسخة", "مكرك", "破解")
    return any(k in low for k in keys)


def do_scan(path):
    got = [s for s in strings_of(path) if looks_interesting(s)]
    print(f"لقيت {len(got)} نص:\n")
    for s in got[:300]:
        print(f"  [{len(s):>3}] {s}")
    if len(got) > 300:
        print(f"\n... و{len(got) - 300} غيرها")


def patch(path, old, new):
    o, n = old.encode(), new.encode()
    if len(n) > len(o):
        sys.exit(f"✗ الجديد أطول ({len(n)} > {len(o)}) — بيخرب الإزاحات. "
                 f"اختصره أو استخدم نفس الطول.")
    data = bytearray(open(path, "rb").read())
    count, i = 0, 0
    while True:
        i = data.find(o, i)
        if i < 0:
            break
        data[i:i + len(o)] = n + b"\x00" * (len(o) - len(n))
        i += len(o)
        count += 1
    if count == 0:
        sys.exit("✗ ما لقيت النص داخل الملف")
    open(path, "wb").write(data)
    print(f"✓ تم تبديل {count} موضع")
    print("  الآن أعد التوقيع:  ldid -S " + path)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__ or "الاستخدام: patch.py file.dylib --scan | patch.py file.dylib OLD NEW")
    if sys.argv[2] == "--scan":
        do_scan(sys.argv[1])
    elif len(sys.argv) >= 4:
        patch(sys.argv[1], sys.argv[2], sys.argv[3])
    else:
        sys.exit("الاستخدام: patch.py file.dylib OLD NEW")
