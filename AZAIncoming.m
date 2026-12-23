#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Traducir lo que llega (auto_translate)
// WhatsApp ya trae hecho el traductor de lo recibido: a mano (mantener el mensaje › Traducir) y
// solo, por chat (datos del contacto › Traducir mensajes). Usa el traductor del iPhone, así que
// nada sale del teléfono. Lo están activando poco a poco; con esta opción sale desde ya.
// WhatsApp decide si lo arma al abrirse: por eso el valor se lee una sola vez y pide reabrir.
// (propiedades de WAABProperties, revisadas en WhatsApp 26.49.75; lo automático necesita iOS 26)
// =====================================================================

static BOOL AZAYes(id self, SEL _cmd) { return YES; }
static BOOL AZAYesQuiet(id self, SEL _cmd, BOOL skip) { return YES; }

__attribute__((constructor)) static void AZAIncomingLoad(void) {
    if (!AZAPrefOn(@"auto_translate")) return;
    Class c = objc_getClass("WAABProperties");
    int n = 0;
    for (NSString *k in @[@"wa_ios_message_translation_enabled", @"ios_message_translation_m2_enabled", @"auto_message_translation_enabled"]) {
        Method a = c ? class_getInstanceMethod(c, NSSelectorFromString(k)) : NULL, b = c ? class_getInstanceMethod(c, NSSelectorFromString([k stringByAppendingString:@"WithSkipExposure:"])) : NULL;
        if (a && !strcmp(method_getTypeEncoding(a) ?: "", "B16@0:8")) { method_setImplementation(a, (IMP)AZAYes); n++; }
        if (b && !strcmp(method_getTypeEncoding(b) ?: "", "B20@0:8B16")) { method_setImplementation(b, (IMP)AZAYesQuiet); n++; }
    }
    AZALog(@"🌐 traducir lo que llega: %d de 5", n);
}
