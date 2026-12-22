#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ver mensajes eliminados (anti-revoke)
// Cuando el otro borra un mensaje "para todos", WhatsApp llama a
//   createDummyForIncomingRevokeIfNeeded:payload:messageRevocationSignal:
// para reemplazar el mensaje por "Se eliminó este mensaje". Si evitamos
// que cree ese reemplazo (devolviendo nil), el mensaje original se queda.
//
// NOTA: el truco de otros tweaks de devolver nil en el PROCESADOR
// (WADecryptedMessagePayloadMessageProcessorRevoke) crashea en esta versión
// (el binario exige "must not return nil"). Por eso enganchamos createDummy,
// que es seguro devolver nil ("no se necesita reemplazo").
//
// Llave: anti_revoke (APAGADA por defecto; la activás vos a propósito).
// =====================================================================

static BOOL AZAAntiRevokeOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"anti_revoke"];
}

// Guardamos la implementación original por clase (puede haber más de una).
static NSMutableDictionary<NSString *, NSValue *> *gAZAROrig;

// Reemplazo: si el anti-revoke está ON, no creamos el "mensaje eliminado".
static id AZACreateDummyRepl(id self, SEL _cmd, id a, id b, id c) {
    BOOL on = AZAAntiRevokeOn();
    AZALog(@"↩️ createDummy llamado (anti_revoke=%d) en %s", on, class_getName(object_getClass(self)));
    if (on) {
        AZALog(@"🚫 anti-revoke: evité el borrado de un mensaje entrante");
        return nil;   // "no se necesita dummy" → el mensaje original se mantiene
    }
    Class k = object_getClass(self);
    while (k) {
        NSString *key = [NSString stringWithFormat:@"%s", class_getName(k)];
        NSValue *v = gAZAROrig[key];
        if (v) {
            id (*o)(id, SEL, id, id, id) = (id (*)(id, SEL, id, id, id))[v pointerValue];
            return o(self, _cmd, a, b, c);
        }
        k = class_getSuperclass(k);
    }
    return nil;
}

// ---- El verdadero anti-revoke: cuando un mensaje YA recibido lo borran, WhatsApp
// lo marca como "revocado" (isRevoked=YES) y lo pinta como "Se eliminó este mensaje".
// Si devolvemos NO, se muestra con su contenido original (si WhatsApp aún lo tiene).
%hook WAMessage
- (BOOL)isRevoked {
    BOOL o = %orig;
    if (o && AZAAntiRevokeOn()) {
        static double last = 0;
        double now = CFAbsoluteTimeGetCurrent();
        if (now - last > 1.5) { last = now; AZALog(@"🚫 anti-revoke: mensaje revocado → lo muestro igual"); }
        return NO;
    }
    return o;
}
%end

%ctor {
    gAZAROrig = [NSMutableDictionary new];
    SEL sel = @selector(createDummyForIncomingRevokeIfNeeded:payload:messageRevocationSignal:);
    unsigned int n = 0;
    Class *cls = objc_copyClassList(&n);
    if (!cls) return;
    int found = 0;
    for (unsigned int i = 0; i < n; i++) {
        Class c = cls[i];
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (!ms) continue;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) {
                IMP orig = method_getImplementation(ms[j]);
                NSString *key = [NSString stringWithFormat:@"%s", class_getName(c)];
                gAZAROrig[key] = [NSValue valueWithPointer:(const void *)orig];
                method_setImplementation(ms[j], (IMP)AZACreateDummyRepl);
                found++;
                AZALog(@"🧩 anti-revoke: enganchado createDummy en %s", class_getName(c));
                break;
            }
        }
        free(ms);
    }
    free(cls);
    if (!found) AZALog(@"⚠️ anti-revoke: no encontré createDummyForIncomingRevoke (¿cambió la versión?)");
}
