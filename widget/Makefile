TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = AZAWidget
AZAWidget_FILES = AZAWidget.m
AZAWidget_CFLAGS = -fobjc-arc
AZAWidget_FRAMEWORKS = Foundation Security
AZAWidget_INSTALL_PATH = /Library/Frameworks
AZAWidget_LDFLAGS = -install_name @executable_path/Frameworks/AZAWidget.dylib

include $(THEOS)/makefiles/library.mk
