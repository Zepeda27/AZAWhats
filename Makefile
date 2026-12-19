TARGET := iphone:clang:latest:14.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = WhatsApp

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AZAWhats

AZAWhats_FILES = Tweak.x WAHooks.xm AZAGhost.xm AZALicense.m AZATheme.m AZASettingsController.m
AZAWhats_CFLAGS = -fobjc-arc
AZAWhats_FRAMEWORKS = UIKit Foundation CoreGraphics
AZAWhats_LIBRARIES = substrate

include $(THEOS)/makefiles/tweak.mk
