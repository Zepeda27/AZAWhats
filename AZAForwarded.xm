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
//
// ---------------------------------------------------------------------
// Reenviar sin etiqueta (lo que ve la OTRA persona)
//
// Al reenviar, WhatsApp hace una copia del mensaje y la marca en
//     -[WAMessage prepareForForwarding:]   (self = copia, arg = original)
// con messageOrigin = 6 y forwardingScore + 1. Al enviar, 6 se convierte en
// isForwarded, que es lo que le muestra "Reenviado" al otro.
// Cuando el original es TUYO, WhatsApp usa messageOrigin = 4 y sale sin
// etiqueta: hacemos lo mismo con todos. Los de canales (10) y stickers (1)
// llevan otra marca y no se tocan.
// Llave: forward_no_label.
// =====================================================================

static BOOL (*gAZAFwdOrig)(id, SEL) = NULL;

static BOOL AZAFwdNeedsUI(id self, SEL _cmd) {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"hide_forwarded"]) return NO;
    return gAZAFwdOrig ? gAZAFwdOrig(self, _cmd) : NO;
}

@interface NSObject (AZAForward)
- (int)messageOrigin;
- (void)setMessageOrigin:(int)origin;
- (id)mutableMediaItem;
- (void)updateMetadataUsingBlock:(void (^)(id metadata))block;
- (void)setForwardingScore:(unsigned int)score;
@end

static void (*gAZAPrepOrig)(id, SEL, id) = NULL;

static void AZAPrepareForForwarding(id self, SEL _cmd, id original) {
    if (gAZAPrepOrig) gAZAPrepOrig(self, _cmd, original);
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"forward_no_label"]) return;
    @try {
        if ([self messageOrigin] != 6) return;
        [self setMessageOrigin:4];
        [[self mutableMediaItem] updateMetadataUsingBlock:^(id metadata) {
            [metadata setForwardingScore:0];
        }];
        AZALog(@"➡️ reenvío sin etiqueta");
    } @catch (NSException *e) {
        AZALog(@"⚠️ reenvío sin etiqueta falló: %@", e.reason);
    }
}

static BOOL AZAPrepInstall(void) {
    if (gAZAPrepOrig) return YES;
    Class c = objc_getClass("WAMessage");
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(@"prepareForForwarding:")) : NULL;
    if (!m) return NO;
    gAZAPrepOrig = (void (*)(id, SEL, id))method_getImplementation(m);
    method_setImplementation(m, (IMP)AZAPrepareForForwarding);
    return YES;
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
    BOOL ui = AZAFwdInstall(), prep = AZAPrepInstall();
    AZALog(@"🧩 reenviado: ocultar=%d, enviar sin etiqueta=%d", ui, prep);
    if (ui && prep) return;
    // Los métodos viven en categorías: si aún no estaban cargadas, reintentar al abrir.
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
        usingBlock:^(NSNotification *n) {
            BOOL ui2 = AZAFwdInstall(), prep2 = AZAPrepInstall();
            AZALog(@"🧩 reenviado (al abrir): ocultar=%d, enviar sin etiqueta=%d", ui2, prep2);
        }];
}
