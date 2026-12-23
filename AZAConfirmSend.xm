#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Confirmar antes de enviar nota de voz o sticker
// (puntos revisados en WhatsApp 26.49.75)
//
// Nota de voz (confirm_voice): al soltar el micrófono, en vez de enviar
//   usamos la misma pausa que WhatsApp aplica cuando entra una llamada:
//   la nota queda en la barra para oírla, borrarla o enviarla.
//   Con la grabación bloqueada (manos libres) ya hay botón de enviar.
//   WhatsApp está pasando la grabación a una barra nueva (PTTComposerFeature,
//   whats_happening_conversation_ptt_chatbar_enabled) que no pasa por estos
//   métodos: con la opción prendida se usa la barra de siempre, que sí pausa.
// Sticker (confirm_sticker): todos los stickers pasan por el mismo método
//   de WAMessageSender; preguntamos ahí.
// =====================================================================

@interface NSObject (AZAConfirm)
- (BOOL)pttRecordingIsActive;
- (BOOL)isPTTRecordingLocked;
- (NSUInteger)activePushRecordingMode;
- (void)interruptPTTRecordingFromSource:(NSUInteger)source;
- (double)chatBarDidRequestPTTDuration:(id)bar;
- (id)delegate;
+ (double)minDurationForTapToLock;
@end

typedef void (*AZARelease)(id, SEL, id);
static AZARelease gInside = NULL, gOutside = NULL;

static BOOL AZAKeepNote(id bar) {
    if (!AZAPrefOn(@"confirm_voice")) return NO;
    if (![bar pttRecordingIsActive] || [bar isPTTRecordingLocked]) return NO;
    if ([bar activePushRecordingMode] != 0) return NO;                    // video instantáneo
    id d = [bar delegate];
    // Un toque corto no llega a enviarse: que WhatsApp haga lo suyo (mismo límite que usa él)
    double least = 0.5;
    Class k = objc_getClass("WAPTTDurationConstants");
    if ([k respondsToSelector:@selector(minDurationForTapToLock)]) least = [k minDurationForTapToLock];
    double t = [d respondsToSelector:@selector(chatBarDidRequestPTTDuration:)] ? [d chatBarDidRequestPTTDuration:bar] : least;
    if (t < least) { AZALog(@"🎙️ toque corto (%.2f de %.2f), no se pausa", t, least); return NO; }
    [bar interruptPTTRecordingFromSource:9];                              // 9 = la app dejó de estar al frente
    AZALog(@"🎙️ nota de voz guardada para confirmar");
    return YES;
}
// La barra nueva, apagada mientras se quiera confirmar
static BOOL (*gNewBar)(id, SEL) = NULL;
static BOOL AZANewBar(id self, SEL _cmd) {
    BOOL on = gNewBar(self, _cmd);
    static BOOL told;
    if (on && AZAPrefOn(@"confirm_voice")) {
        if (!told) { told = YES; AZALog(@"🎙️ confirmar voz: se usa la barra de siempre en vez de la nueva"); }
        return NO;
    }
    return on;
}
// Solo para el registro: por dónde salió cada nota
typedef void (*AZAStop)(id, SEL, NSUInteger, id, NSUInteger, id, id, BOOL, id);
static AZAStop gStop = NULL;
static void AZAStopNote(id self, SEL _cmd, NSUInteger end, id chat, NSUInteger where, id metrics, id att, BOOL once, id done) {
    if (AZAPrefOn(@"confirm_voice")) AZALog(@"🎙️ nota enviada (fin=%lu)", (unsigned long)end);
    gStop(self, _cmd, end, chat, where, metrics, att, once, done);
}

static void AZAReleaseIn(id self, SEL _cmd, id ev)  { if (!AZAKeepNote(self)) gInside(self, _cmd, ev); }
static void AZAReleaseOut(id self, SEL _cmd, id ev) { if (!AZAKeepNote(self)) gOutside(self, _cmd, ev); }

// ---------------------------------------------------------------------
typedef void (*AZASticker)(id, SEL, id, id, int, id, id, BOOL, id, id);
static AZASticker gSticker = NULL;
static UIWindow *gAsk = nil;

static UIWindowScene *AZAFrontScene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)s;
    return nil;
}

static void AZASendSticker(id self, SEL _cmd, id sticker, id att, int origin, id sessions, id vc, BOOL premium, id before, id done) {
    UIWindowScene *scene = AZAPrefOn(@"confirm_sticker") && [NSThread isMainThread] ? AZAFrontScene() : nil;
    if (!scene) { gSticker(self, _cmd, sticker, att, origin, sessions, vc, premium, before, done); return; }
    if (gAsk) return;   // doble toque
    id b = [before copy], c = [done copy];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"¿Enviar este sticker?" en:@"Send this sticker?"]
                                                               message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel
                                        handler:^(UIAlertAction *x) { gAsk.hidden = YES; gAsk = nil; }]];
    UIAlertAction *go = [UIAlertAction actionWithTitle:[AZATheme t:@"Enviar" en:@"Send"] style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *x) {
        gAsk.hidden = YES; gAsk = nil;
        gSticker(self, _cmd, sticker, att, origin, sessions, vc, premium, b, c);
    }];
    [a addAction:go];
    a.preferredAction = go;
    gAsk = [[UIWindow alloc] initWithWindowScene:scene];
    gAsk.windowLevel = UIWindowLevelAlert + 1;      // por encima del teclado de stickers
    gAsk.rootViewController = [UIViewController new];
    gAsk.hidden = NO;
    [gAsk.rootViewController presentViewController:a animated:YES completion:nil];
}

// ---------------------------------------------------------------------
static BOOL AZASwapC(const char *cls, NSString *sel, IMP repl, void **orig) {
    if (*orig) return YES;
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m) return NO;
    *orig = (void *)method_getImplementation(m);
    method_setImplementation(m, repl);
    return YES;
}
static BOOL AZAConfirmInstall(void) {
    Class bar = objc_getClass("WAChatBar");
    BOOL can = YES;
    for (NSString *s in @[@"pttRecordingIsActive", @"isPTTRecordingLocked", @"activePushRecordingMode",
                          @"interruptPTTRecordingFromSource:", @"delegate"])
        can = can && [bar instancesRespondToSelector:NSSelectorFromString(s)];
    BOOL v = can
        && AZASwapC("WAChatBar", @"pushRecordingButtonInsideReleasedImplWithEvent:", (IMP)AZAReleaseIn, (void **)&gInside)
        && AZASwapC("WAChatBar", @"pushRecordingButtonOutsideReleasedImplWithEvent:", (IMP)AZAReleaseOut, (void **)&gOutside);
    BOOL s = AZASwapC("WAMessageSender", @"sendMessageWithSticker:attachments:messageOrigin:inChatSessions:fromViewController:isPremiumMessage:beforeSendCallback:completionWithError:",
                      (IMP)AZASendSticker, (void **)&gSticker);
    BOOL n = AZASwapC("WAABProperties", @"whats_happening_conversation_ptt_chatbar_enabled", (IMP)AZANewBar, (void **)&gNewBar);
    AZASwapC("WAPTTComponentV2", @"stopPTTRecordingWithEndState:inChatSession:location:draftMetrics:messageAttachments:isViewOnce:completionBlock:",
             (IMP)AZAStopNote, (void **)&gStop);
    AZALog(@"✋ confirmar envío: voz=%d (barra=%d), sticker=%d", v, n, s);
    return v && s;
}
%ctor {
    if (!AZAConfirmInstall())
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
            usingBlock:^(NSNotification *n) { AZAConfirmInstall(); }];
}
