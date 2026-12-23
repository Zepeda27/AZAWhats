#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAAlerts.h"
#import "AZAChats.h"
#import "AZAGuest.h"
#import "AZAPins.h"
#import "AZAPrefs.h"
#import "AZAPrivacy.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Leer sin marcar (quiet_read)
// En la lista, al mantener presionado un chat sale "Leer sin marcar": se abre completo y, hasta
// salir de él, WhatsApp no manda el visto azul ni lo pone como leído. Los demás chats, normales.
// Aquí también está la última puerta del visto azul: toda confirmación de lectura sale por
// XMPPConnectionMain, venga de donde venga.
// (métodos revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

@interface NSObject (AZAQuiet)
+ (id)actionWithTitle:(NSString *)title image:(UIImage *)image style:(NSInteger)style handler:(void (^)(void))handler;
- (BOOL)isNewsletterChat;
@end

static __weak UIViewController *gReading;                        // el chat abierto así

static void AZAEnd(NSString *why) { gReading = nil; AZAQuietSet(nil, nil); AZALog(@"📖 leer sin marcar: %@", why); }
static BOOL gOn;
static void AZAReadQuietly(id session) {
    NSString *jid = AZAJidText(session), *other = nil;
    for (AZAChat *c in AZAChatList()) if ([c.jid isEqual:jid] || [c.other isEqual:jid]) { jid = c.jid; other = c.other; break; }
    if (!jid) { AZALog(@"📖 leer sin marcar: no sé qué chat es"); return; }
    AZAQuietSet(jid, other);
    gReading = nil; gOn = YES;
    AZALog(@"📖 leer sin marcar: abierto");
    AZAOpenSession(session);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gOn && !gReading) { gOn = NO; AZAEnd(@"no se abrió"); } });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AZAToast(@"book", T(@"Leyendo sin marcar", @"Reading without marking"), T(@"Al salir seguirá como no leído. Si escribes o reaccionas, sí se nota.", @"It stays unread when you leave. Replying or reacting will show."), nil);
    });
}

static NSArray *(*oActions)(id, SEL, id, id);
static NSArray *nActions(id self, SEL _cmd, id session, id view) {
    NSArray *all = oActions(self, _cmd, session, view);
    Class act = objc_getClass("WAAction");
    BOOL quiet = AZAPrefOn(@"quiet_read"), guest = AZAPrefOn(@"guest_mode"), pin = AZAPrefOn(@"more_pins");
    if (!(quiet || guest || pin) || ![all isKindOfClass:NSArray.class] || !all.count || !session || ![all.firstObject isKindOfClass:act]) return all;
    if ([session respondsToSelector:@selector(isNewsletterChat)] && [session isNewsletterChat]) return all;
    NSMutableArray *mine = [NSMutableArray array];
    void (^add)(NSString *, NSString *, void (^)(void)) = ^(NSString *title, NSString *icon, void (^go)(void)) {
        id a = [act actionWithTitle:title image:[UIImage systemImageNamed:icon] style:0 handler:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), go);      // que se cierre la vista previa
        }];
        if (a) [mine addObject:a];
    };
    if (pin) {
        NSString *jid = AZAJidText(session);
        BOOL on = AZAPinned(jid, nil);
        add(on ? T(@"Quitar de arriba", @"Remove from top") : T(@"Fijar arriba", @"Pin on top"), on ? @"pin.slash" : @"pin.circle", ^{
            NSString *id_ = jid, *other = nil;
            for (AZAChat *c in AZAChatList()) if ([c.jid isEqual:jid] || [c.other isEqual:jid]) { id_ = c.jid; other = c.other; break; }
            AZAPinSet(id_, other, !on);
        });
    }
    if (quiet) add(T(@"Leer sin marcar", @"Read without marking"), @"book", ^{ AZAReadQuietly(session); });
    if (guest) add(T(@"Prestar solo este chat", @"Lend only this chat"), @"person.badge.key", ^{
        NSString *jid = AZAJidText(session), *other = nil;
        for (AZAChat *c in AZAChatList()) if ([c.jid isEqual:jid] || [c.other isEqual:jid]) { jid = c.jid; other = c.other; break; }
        AZAGuestStart(jid, other);
    });
    return mine.count ? [mine arrayByAddingObjectsFromArray:all] : all;
}

static void (*oShown)(UIViewController *, SEL, BOOL);
static void nShown(UIViewController *self, SEL _cmd, BOOL a) {
    oShown(self, _cmd, a);
    SEL s = NSSelectorFromString(@"chatSession");
    if ([self respondsToSelector:s] && AZAQuiet(((id (*)(id, SEL))objc_msgSend)(self, s))) gReading = self;
    else if (gOn && gReading != self) { gOn = NO; AZAEnd(@"se abrió otro chat"); }
}
static void (*oGone)(UIViewController *, SEL, BOOL);
static void nGone(UIViewController *self, SEL _cmd, BOOL a) {
    oGone(self, _cmd, a);
    if (!gReading || self != gReading || [self.navigationController.viewControllers containsObject:self]) return;     // solo entró a la foto o a los datos
    gReading = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{         // lo que WhatsApp deja para el final
        if (gReading || !gOn) return;
        gOn = NO;
        AZAEnd(@"terminado");
    });
}

// La última puerta
static void (*oSend)(id, SEL, id, id);
static void nSend(id self, SEL _cmd, id msgs, id origin) {
    if (![msgs isKindOfClass:NSArray.class] || ![msgs count]) { oSend(self, _cmd, msgs, origin); return; }
    SEL st = NSSelectorFromString(@"isStatusMessage");
    NSMutableArray *ok = [NSMutableArray array];
    for (id m in msgs) {
        BOOL status = [m respondsToSelector:st] && ((BOOL (*)(id, SEL))objc_msgSend)(m, st);        // los estados tienen su propia opción
        if (status || !AZAHideFor(@"hide_bluetick", m)) [ok addObject:m];
    }
    NSUInteger cut = [msgs count] - ok.count;
    if (!cut) { oSend(self, _cmd, msgs, origin); return; }
    AZALog(@"✔️ visto azul frenado en la salida: %lu", (unsigned long)cut);
    if (ok.count) oSend(self, _cmd, ok, origin);
}

static BOOL AZASwapIn(const char *cls, NSString *sel, const char *types, void *to, void **old) {
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) { AZALog(@"📖 leer sin marcar: cambió %@", sel); return NO; }
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, method_getName(m), (IMP)to, types)) method_setImplementation(m, (IMP)to);
    return YES;
}
__attribute__((constructor)) static void AZAQuietLoad(void) {
    AZASwapIn("XMPPConnectionMain", @"sendReadReceiptsForMessagesIfNeeded:peripheralDeviceOrigin:", "v32@0:8@16@24", (void *)nSend, (void **)&oSend);
    if (AZASwapIn("WAChatViewController", @"viewDidAppear:", "v20@0:8B16", (void *)nShown, (void **)&oShown)
        && AZASwapIn("WAChatViewController", @"viewDidDisappear:", "v20@0:8B16", (void *)nGone, (void **)&oGone))
        AZASwapIn("WAChatListViewController", @"actionsForChatSession:sourceView:", "@32@0:8@16@24", (void *)nActions, (void **)&oActions);
}
