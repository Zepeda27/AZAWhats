TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = AZANotifTone
AZANotifTone_FILES = AZANotifTone.m
AZANotifTone_CFLAGS = -fobjc-arc
AZANotifTone_FRAMEWORKS = Foundation UserNotifications Security
AZANotifTone_INSTALL_PATH = /Library/Frameworks
AZANotifTone_LDFLAGS = -install_name @executable_path/Frameworks/AZANotifTone.dylib

include $(THEOS)/makefiles/library.mk
