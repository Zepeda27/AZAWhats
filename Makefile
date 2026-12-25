TARGET := iphone:clang:latest:15.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = WhatsApp

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AZAWhats

AZAWhats_FILES = Tweak.x WAHooks.xm AZAGhost.xm fishhook.c AZAStatus.xm AZAAvatars.xm AZAStatusTray.xm AZAStatusTop.xm AZAStatusGrid.xm AZALicense.m AZATheme.m AZASettingsController.m AZAIcons.m AZAFonts.xm AZAColors.xm AZALock.xm AZAViewOnce.xm AZAAntiRevoke.xm AZAForwarded.xm AZAExtras.xm AZAExtras2.xm AZAExtras3.xm AZAChatTools.xm AZAOnline.xm AZAConfirmSend.xm AZATabAW.xm AZATabs.m AZAAds.m AZAChannels.xm AZASendOriginal.xm AZANotes.m AZAVault.m AZAGlass.m AZAProfile.m AZACallRec.m AZACards.m AZADB.m AZAChats.m AZAPrivacy.m AZAStats.m AZAFiles.m AZASounds.m AZATone.c AZAAlerts.m AZAIntruder.m AZACapsule.m AZAWaiting.m AZATranslator.m AZATranslate.swift AZAGeo.c AZAPlaces.m AZALink.c AZALinks.m AZAQuiet.m AZAGuest.m AZAUndoSend.m AZAWords.m AZAAwake.m AZAIncoming.m AZAPins.m AZAWall.m AZAFx.m AZABubbles.m AZAMetaAI.xm AZANotifSound.m AZAReminders.m AZAFakeContacts.m AZAKeepAwake.m AZAFocus.m AZASaveProfilePhoto.m AZAStorage.m AZACrypt.c AZAUnzip.c AZASwap.c AZACloud.m AZAMega.m AZARestore.m AZABackup.m AZABackupScreen.m AZATools.m AZACrash.m AZALog.m
AZAWhats_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
AZAWhats_FRAMEWORKS = UIKit Foundation CoreGraphics AVFoundation QuartzCore LocalAuthentication SafariServices UniformTypeIdentifiers Photos Security Network AuthenticationServices CoreData QuickLook ImageIO AudioToolbox UserNotifications CoreImage CoreMedia CoreVideo NaturalLanguage MapKit CoreLocation
AZAWhats_LIBRARIES = sqlite3 z
# Traductor de Apple (iOS 18): el SDK no lo trae, ver stubs/README.md.
# "weak": si el iPhone no lo tiene, no pasa nada. Sin autolink: el SDK 16.5 trae uno privado con el mismo nombre
AZAWhats_SWIFTFLAGS = -Fstubs $(foreach f,Translation _Translation_SwiftUI,-Xfrontend -disable-autolink-framework -Xfrontend $(f))
AZAWhats_LDFLAGS = $(foreach f,Translation _Translation_SwiftUI,-weak_library stubs/$(f).framework/$(f).tbd) -weak_framework SwiftUI

include $(THEOS)/makefiles/tweak.mk
