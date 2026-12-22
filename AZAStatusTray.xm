#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Estados arriba en Chats (tray nativo)
// WhatsApp YA trae la barra de estados arriba de los Chats
// (WAChatListStatusHeaderPlugin), pero está apagada por un candado:
// el método "isStatusInChatsEnabled". Acá lo forzamos a YES.
//
// EXPERIMENTAL: vive en código Swift de WhatsApp. Por eso:
//  - Viene APAGADO de fábrica (llave "status_tray").
//  - Se revisa la llave EN VIVO en cada llamada: si lo apagás, vuelve
//    al comportamiento original sin reinstalar.
//  - Si WhatsApp se cierra al abrir con esto prendido, apagá la llave
//    (o reinstalá el build anterior) y lo seguimos afinando.
// =====================================================================

static BOOL AZATrayOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"status_tray"];
}

static SEL _selEnabled;
static SEL _selCache;

// Reemplaza una implementación bool por una que devuelve YES si el
// interruptor está prendido; si no, llama a la original.
static void AZASwizzleReturnYES(Class c, SEL sel) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    const char *enc = method_getTypeEncoding(m);
    // Aceptar bool (B), signed char/BOOL (c) y unsigned char (C).
    if (!enc || (enc[0] != 'B' && enc[0] != 'c' && enc[0] != 'C')) return;
    IMP origImp = method_getImplementation(m);
    IMP newImp = imp_implementationWithBlock(^BOOL(id selfRef) {
        if (AZATrayOn()) return YES;
        return ((BOOL (*)(id, SEL))origImp)(selfRef, sel);
    });
    method_setImplementation(m, newImp);
}

%ctor {
    // Antes esta barra usaba la llave de la cuadrícula: quien la tenía prendida la conserva
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (![d boolForKey:@"aza_split_tray"]) {
        [d setBool:YES forKey:@"aza_split_tray"];
        if ([d boolForKey:@"status_grid"]) [d setBool:YES forKey:@"status_tray"];
    }

    _selEnabled = NSSelectorFromString(@"isStatusInChatsEnabled");
    _selCache   = NSSelectorFromString(@"cacheStatusInChatsEnabled");

    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    if (!all) return;
    for (unsigned int i = 0; i < n; i++) {
        Class c = all[i];
        // Revisar TODAS las clases: el método tiene un nombre muy específico,
        // así que no hay riesgo de tocar otra cosa.
        AZASwizzleReturnYES(c, _selEnabled);
        AZASwizzleReturnYES(c, _selCache);
        Class meta = object_getClass((id)c);
        AZASwizzleReturnYES(meta, _selEnabled);
        AZASwizzleReturnYES(meta, _selCache);
    }
    free(all);
}
