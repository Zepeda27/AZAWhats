#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ocultar la etiqueta "Reenviado"
//
// WhatsApp (revisado en 26.49.75) decide si pinta la etiqueta con UN método:
//     -[WAMessage needsForwardedMessageUI]
// Lo consultan todos los que la dibujan: el armador del globo
// (forwardedMessageSlices:isFirstSlice:), la fila de la hora
// (showsForwardedLabelBeforeTimestamp:) y los audios (WAMessageAudioSlice).
// Si responde NO, la etiqueta ni se crea y no queda hueco.
//
// Solo cambia lo que se ve en ESTE teléfono; no toca lo que se envía.
// Llave: hide_forwarded.
// =====================================================================

static BOOL (*gAZAFwdOrig)(id, SEL) = NULL;

static BOOL AZAFwdNeedsUI(id self, SEL _cmd) {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"hide_forwarded"]) return NO;
    return gAZAFwdOrig ? gAZAFwdOrig(self, _cmd) : NO;
}

static BOOL AZAFwdInstall(void) {
    if (gAZAFwdOrig) return YES;
    Class c = objc_getClass("WAMessage");
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(@"needsForwardedMessageUI")) : NULL;
    if (!m) return NO;
    gAZAFwdOrig = (BOOL (*)(id, SEL))method_getImplementation(m);   // antes de cambiarlo
    method_setImplementation(m, (IMP)AZAFwdNeedsUI);
    return YES;
}

%ctor {
    if (AZAFwdInstall()) { AZALog(@"🧩 reenviado: enganchado"); return; }
    // El método vive en una categoría: si aún no estaba cargada, reintentar al abrir.
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
        usingBlock:^(NSNotification *n) {
            AZALog(AZAFwdInstall() ? @"🧩 reenviado: enganchado (al abrir)"
                                   : @"⚠️ reenviado: no encontré needsForwardedMessageUI en esta versión");
        }];
}
