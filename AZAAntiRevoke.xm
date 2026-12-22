#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ver mensajes eliminados (anti-revoke)
//
// Cuando el otro borra un mensaje "para todos", WhatsApp marca el mensaje
// como "revocado" (isRevoked=YES) y lo pinta como "Se eliminó este mensaje".
// Si hacemos que isRevoked devuelva NO, se muestra con su contenido original.
//
// Como isRevoked puede estar en varias clases (no solo WAMessage), lo
// enganchamos en TODAS las clases que lo implementen (swizzle por runtime),
// igual que hicimos con el "ver una vez".
//
// Además bloqueamos createDummyForIncomingRevokeIfNeeded (caso de revoke que
// llega antes que el mensaje). Devolver nil ahí es seguro.
//
// Llave: anti_revoke.
// =====================================================================

static BOOL AZAAntiRevokeOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"anti_revoke"];
}

// ---------- (1) isRevoked -> NO en TODAS las clases ----------
static NSMutableDictionary<NSString *, NSValue *> *gAZARevOrig;

static BOOL AZAIsRevokedRepl(id self, SEL _cmd) {
    // Buscar la implementación original de esta clase (o su superclase).
    BOOL orig = NO;
    Class k = object_getClass(self);
    while (k) {
        NSValue *v = gAZARevOrig[[NSString stringWithFormat:@"%s", class_getName(k)]];
        if (v) { BOOL (*o)(id, SEL) = (BOOL (*)(id, SEL))[v pointerValue]; orig = o(self, _cmd); break; }
        k = class_getSuperclass(k);
    }
    if (orig && AZAAntiRevokeOn()) {
        static double last = 0;
        double now = CFAbsoluteTimeGetCurrent();
        if (now - last > 1.0) { last = now; AZALog(@"🚫 anti-revoke: isRevoked=YES en %s → devuelvo NO", class_getName(object_getClass(self))); }
        return NO;
    }
    return orig;
}

static void AZASwizzleIsRevoked(void) {
    gAZARevOrig = [NSMutableDictionary new];
    SEL sel = @selector(isRevoked);
    unsigned int n = 0;
    Class *cls = objc_copyClassList(&n);
    if (!cls) return;
    int found = 0;
    NSMutableArray *names = [NSMutableArray array];
    for (unsigned int i = 0; i < n; i++) {
        Class c = cls[i];
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (!ms) continue;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) {
                const char *enc = method_getTypeEncoding(ms[j]);
                if (enc && (enc[0] == 'c' || enc[0] == 'B')) {   // devuelve BOOL
                    IMP orig = method_getImplementation(ms[j]);
                    gAZARevOrig[[NSString stringWithFormat:@"%s", class_getName(c)]] = [NSValue valueWithPointer:(const void *)orig];
                    method_setImplementation(ms[j], (IMP)AZAIsRevokedRepl);
                    found++;
                    if (names.count < 12) [names addObject:[NSString stringWithUTF8String:class_getName(c)]];
                }
                break;
            }
        }
        free(ms);
    }
    free(cls);
    AZALog(@"🧩 anti-revoke: isRevoked enganchado en %d clases: %@", found, [names componentsJoinedByString:@", "]);
}

// ---------- (2) createDummyForIncomingRevokeIfNeeded -> nil ----------
static NSMutableDictionary<NSString *, NSValue *> *gAZADummyOrig;

static id AZACreateDummyRepl(id self, SEL _cmd, id a, id b, id c) {
    if (AZAAntiRevokeOn()) {
        AZALog(@"🚫 anti-revoke: bloqueé createDummy (revoke-antes-del-mensaje)");
        return nil;
    }
    Class k = object_getClass(self);
    while (k) {
        NSValue *v = gAZADummyOrig[[NSString stringWithFormat:@"%s", class_getName(k)]];
        if (v) { id (*o)(id, SEL, id, id, id) = (id (*)(id, SEL, id, id, id))[v pointerValue]; return o(self, _cmd, a, b, c); }
        k = class_getSuperclass(k);
    }
    return nil;
}

static void AZASwizzleCreateDummy(void) {
    gAZADummyOrig = [NSMutableDictionary new];
    SEL sel = @selector(createDummyForIncomingRevokeIfNeeded:payload:messageRevocationSignal:);
    unsigned int n = 0;
    Class *cls = objc_copyClassList(&n);
    if (!cls) return;
    for (unsigned int i = 0; i < n; i++) {
        Class c = cls[i];
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (!ms) continue;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) {
                IMP orig = method_getImplementation(ms[j]);
                gAZADummyOrig[[NSString stringWithFormat:@"%s", class_getName(c)]] = [NSValue valueWithPointer:(const void *)orig];
                method_setImplementation(ms[j], (IMP)AZACreateDummyRepl);
                AZALog(@"🧩 anti-revoke: enganchado createDummy en %s", class_getName(c));
                break;
            }
        }
        free(ms);
    }
    free(cls);
}

// ---------- (3) LA CLAVE: tratar el borrado entrante como "demasiado viejo" ----------
// El procesador consulta isRevokeTooOldForMessageToRevoke: antes de borrar. Si
// decimos que SÍ es demasiado viejo, WhatsApp ignora el borrado silenciosamente
// (quietlyIgnoreDisallowedRevokeMessage) y el mensaje original se queda intacto.
static BOOL (*gAZAOrigTooOld)(id, SEL, id, id) = NULL;

static BOOL AZATooOldRepl(id self, SEL _cmd, id a, id b) {
    // "Guardar estados borrados" también vale para la copia del estado en los chats
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"save_deleted_status"]) {
        SEL st = NSSelectorFromString(@"isStatusMessage"), me = NSSelectorFromString(@"isFromMe");
        if ([a respondsToSelector:st] && [a respondsToSelector:me]) {
            BOOL (*ask)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
            if (ask(a, st) && !ask(a, me)) return YES;
        }
    }
    if (AZAAntiRevokeOn()) {
        static double last = 0;
        double now = CFAbsoluteTimeGetCurrent();
        if (now - last > 0.8) { last = now; AZALog(@"🚫 anti-revoke: borrado tratado como 'demasiado viejo' → el mensaje se queda"); }
        return YES;
    }
    return gAZAOrigTooOld ? gAZAOrigTooOld(self, _cmd, a, b) : NO;
}

static void AZASwizzleTooOld(void) {
    Class c = objc_getClass("WADecryptedMessagePayloadMessageProcessorRevoke");
    if (!c) { AZALog(@"⚠️ anti-revoke: no existe el procesador de revoke"); return; }
    SEL sel = @selector(isRevokeTooOldForMessageToRevoke:messageRevocationSignal:);
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { AZALog(@"⚠️ anti-revoke: no existe isRevokeTooOld"); return; }
    gAZAOrigTooOld = (BOOL (*)(id, SEL, id, id))method_getImplementation(m);
    method_setImplementation(m, (IMP)AZATooOldRepl);
    AZALog(@"🧩 anti-revoke: enganchado isRevokeTooOld (ignora el borrado entrante)");
}

%ctor {
    AZASwizzleTooOld();      // ← la técnica principal
    AZASwizzleCreateDummy();
    AZASwizzleIsRevoked();
}
