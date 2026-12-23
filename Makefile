TARGET := iphone:clang:latest:14.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = WhatsApp

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AZAWhats

AZAWhats_FILES = Tweak.x WAHooks.xm AZAGhost.xm fishhook.c AZAStatus.xm AZAAvatars.xm AZAStatusTray.xm AZAStatusTop.xm AZAStatusGrid.xm AZALicense.m AZATheme.m AZASettingsController.m AZAIcons.m AZAFonts.xm AZAColors.xm AZALock.xm AZAViewOnce.xm AZAAntiRevoke.xm AZAForwarded.xm AZAExtras.xm AZAExtras2.xm AZAExtras3.xm AZAChatTools.xm AZAOnline.xm AZAConfirmSend.xm AZATabAW.xm AZATabs.m AZAAds.m AZAChannels.xm AZASendOriginal.xm AZANotes.m AZAVault.m AZAGlass.m AZAProfile.m AZACallRec.m AZACards.m AZADB.m AZAChats.m AZAPrivacy.m AZAStats.m AZAFiles.m AZASounds.m AZATone.c AZAAlerts.m AZAIntruder.m AZACapsule.m AZAWaiting.m AZAStorage.m AZACrypt.c AZAUnzip.c AZASwap.c AZACloud.m AZAMega.m AZARestore.m AZABackup.m AZABackupScreen.m AZATools.m AZACrash.m AZALog.m
AZAWhats_CFLAGS = -fobjc-arc
AZAWhats_FRAMEWORKS = UIKit Foundation CoreGraphics AVFoundation QuartzCore LocalAuthentication SafariServices UniformTypeIdentifiers Photos Security Network AuthenticationServices CoreData QuickLook ImageIO AudioToolbox UserNotifications CoreImage CoreMedia CoreVideo
AZAWhats_LIBRARIES = sqlite3 z

include $(THEOS)/makefiles/tweak.mk
