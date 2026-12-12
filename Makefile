# ═══════════════════════════════════════════════════════════
#  Makefile — بديل اختياري لو عندك Theos
#  (ما تحتاجه لو استخدمت build.sh)
#
#    export THEOS=~/theos
#    make            ← يبني .dylib
#    make package    ← يبني .deb
# ═══════════════════════════════════════════════════════════

TARGET := iphone:clang:latest:13.0
ARCHS  := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = GeniusHack
GeniusHack_FILES = GeniusHack.m
GeniusHack_CFLAGS = -fobjc-arc
GeniusHack_FRAMEWORKS = UIKit Foundation QuartzCore CoreGraphics
GeniusHack_INSTALL_PATH = /usr/lib/TweakInject

include $(THEOS_MAKE_PATH)/tweak.mk
