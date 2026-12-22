#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Notificaciones sin contenido · Bloquear capturas ·
// Más chats al reenviar · Siempre en HD · Guardar estados borrados
// (puntos revisados en WhatsApp 26.49.75)
// =====================================================================

@interface NSObject (AZAExtras2)
- (void)setShowMessagePreview:(BOOL)show;
- (void)reconfigureUserNotificationSettingsForShowMessagePreview;
@end

// ---------------------------------------------------------------------
// Ocultar contenido en notificaciones (hide_notif_content)
// Maneja el mismo ajuste que Ajustes > Notificaciones > Mostrar vista previa,
// así también vale para los avisos que llegan con WhatsApp cerrado.
// ---------------------------------------------------------------------
static BOOL (*gPreviewOrig)(id, SEL) = NULL;
static __weak id gNotifCenter = nil;

static void AZAApplyPreview(BOOL toggled) {
    id center = gNotifCenter;
    if (!center || !gPreviewOrig || ![center respondsToSelector:@selector(setShowMessagePreview:)]) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    BOOL hide = AZAPrefOn(@"hide_notif_content");
    BOOL showing = gPreviewOrig(center, @selector(showMessagePreview));
    if (hide && showing) {
        [d setBool:YES forKey:@"aza_preview_was_on"];      // para devolverlo al apagar
        [center setShowMessagePreview:NO];
    } else if (toggled && !hide && [d boolForKey:@"aza_preview_was_on"]) {
        [d removeObjectForKey:@"aza_preview_was_on"];
        [center setShowMessagePreview:YES];
    } else return;
    id app = [UIApplication sharedApplication].delegate;
    if ([app respondsToSelector:@selector(reconfigureUserNotificationSettingsForShowMessagePreview)])
        [app reconfigureUserNotificationSettingsForShowMessagePreview];
    AZALog(@"🔔 contenido en notificaciones: %@", hide ? @"oculto" : @"visible");
}
static BOOL AZAShowPreview(id self, SEL _cmd) {
    if (!gNotifCenter) {
        gNotifCenter = self;
        dispatch_async(dispatch_get_main_queue(), ^{ AZAApplyPreview(NO); });
    }
    return AZAPrefOn(@"hide_notif_content") ? NO : gPreviewOrig(self, _cmd);
}

// ---------------------------------------------------------------------
// Bloquear capturas (block_screenshots)
// Marca las ventanas para que iOS no las incluya en capturas ni grabaciones
// (lo mismo que hace iOS con los campos de contraseña).
// ---------------------------------------------------------------------
static BOOL gShielded = NO;
static void AZAShieldWindow(UIWindow *w, BOOL on) {
    SEL s = NSSelectorFromString(@"setDisableUpdateMask:");
    if ([w.layer respondsToSelector:s])
        ((void (*)(id, SEL, uint32_t))objc_msgSend)(w.layer, s, on ? ((1u << 1) | (1u << 4)) : 0u);
}
static void AZAApplyShield(void) {
    BOOL on = AZAPrefOn(@"block_screenshots");
    if (!on && !gShielded) return;
    gShielded = on;
    BOOL supported = [CALayer instancesRespondToSelector:NSSelectorFromString(@"setDisableUpdateMask:")];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)s).windows) AZAShieldWindow(w, on);
    AZALog(@"📵 bloquear capturas: %d (compatible=%d)", on, supported);
}

// ---------------------------------------------------------------------
// Más chats al reenviar (unlimited_forward): de 5 a 20.
// "Reenviado muchas veces" (1 chat) y contactos nuevos siguen con el límite
// de WhatsApp.
// ---------------------------------------------------------------------
static const NSInteger kAZAForwardChats = 20;
static NSInteger (*gLim01)(id, SEL) = NULL, (*gLim24)(id, SEL) = NULL;
static BOOL (*gGrp1)(id, SEL) = NULL, (*gGrp24)(id, SEL) = NULL;
static NSInteger AZALim01(id s, SEL c) { NSInteger o = gLim01(s, c); return AZAPrefOn(@"unlimited_forward") ? MAX(o, kAZAForwardChats) : o; }
static NSInteger AZALim24(id s, SEL c) { NSInteger o = gLim24(s, c); return AZAPrefOn(@"unlimited_forward") ? MAX(o, kAZAForwardChats) : o; }
static BOOL AZAGrp1(id s, SEL c)  { return AZAPrefOn(@"unlimited_forward") ? NO : gGrp1(s, c); }
static BOOL AZAGrp24(id s, SEL c) { return AZAPrefOn(@"unlimited_forward") ? NO : gGrp24(s, c); }

// ---------------------------------------------------------------------
// Enviar siempre en HD (always_hd): el HD normal y gratis de WhatsApp,
// ya elegido al abrir la vista previa de fotos y videos.
// ---------------------------------------------------------------------
static BOOL (*gHDOrig)(id, SEL) = NULL;
static BOOL AZAGlobalHD(id s, SEL c) { return AZAPrefOn(@"always_hd") ? YES : gHDOrig(s, c); }

// ---------------------------------------------------------------------
// Guardar estados borrados (save_deleted_status)
// Si el dueño borra su estado, ignoramos ese borrado: se sigue viendo hasta
// que venza. Los borrados propios (isFromMe) pasan normal.
// ---------------------------------------------------------------------
static void (*gStatusOrig)(id, SEL, id, id, BOOL, id) = NULL;
static void AZAStatusRevoke(id s, SEL c, id messageID, id sender, BOOL fromMe, id ctx) {
    if (!fromMe && AZAPrefOn(@"save_deleted_status")) { AZALog(@"🗂 estado borrado por su dueño: se conserva"); return; }
    gStatusOrig(s, c, messageID, sender, fromMe, ctx);
}

// ---------------------------------------------------------------------
static BOOL AZASwap2(const char *cls, NSString *sel, IMP repl, void **orig) {
    if (*orig) return YES;
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m) return NO;
    *orig = (void *)method_getImplementation(m);
    method_setImplementation(m, repl);
    return YES;
}
static BOOL AZAInstall2(void) {
    BOOL n = AZASwap2("WAMessageNotificationCenter", @"showMessagePreview", (IMP)AZAShowPreview, (void **)&gPreviewOrig);
    BOOL f = AZASwap2("WAABProperties", @"forward_score_0_1_chat_limit", (IMP)AZALim01, (void **)&gLim01);
    f = AZASwap2("WAABProperties", @"forward_score_2_4_chat_limit", (IMP)AZALim24, (void **)&gLim24) && f;
    f = AZASwap2("WAABProperties", @"forward_score_1_group_limit_enabled", (IMP)AZAGrp1, (void **)&gGrp1) && f;
    f = AZASwap2("WAABProperties", @"forward_score_2_4_group_limit_enabled", (IMP)AZAGrp24, (void **)&gGrp24) && f;
    BOOL h = AZASwap2("WAContext", @"isMediaUploadGlobalHDEnabled", (IMP)AZAGlobalHD, (void **)&gHDOrig);
    BOOL s = AZASwap2("WADecryptedMessagePayloadMessageProcessorRevoke",
                      @"revokeIncomingWAStatusMessage:senderJID:isFromMe:userContext:",
                      (IMP)AZAStatusRevoke, (void **)&gStatusOrig);
    AZALog(@"🧩 extras2: notif=%d, reenviar=%d, hd=%d, estados=%d", n, f, h, s);
    return n && f && h && s;
}

%ctor {
    BOOL ready = AZAInstall2();
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSOperationQueue *mq = [NSOperationQueue mainQueue];
    if (!ready) [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
                            usingBlock:^(NSNotification *n) { AZAInstall2(); }];
    // Ventanas nuevas (alertas, visor, llamadas) también quedan protegidas
    [nc addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:mq
                usingBlock:^(NSNotification *n) {
        if ([n.object isKindOfClass:UIWindow.class] && AZAPrefOn(@"block_screenshots")) {
            gShielded = YES; AZAShieldWindow(n.object, YES);
        }
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:mq
                usingBlock:^(NSNotification *n) { if (!gShielded) AZAApplyShield(); }];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:mq usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"block_screenshots"]) AZAApplyShield();
        if ([n.object isEqual:@"hide_notif_content"]) AZAApplyPreview(YES);
    }];
}
