#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Estados arriba en Chats (tray nativo)
// WhatsApp YA trae la barra de estados arriba de los Chats
// (WAChatListStatusHeaderPlugin), pero está apagada por un candado:
// el método "isStatusInChatsEnabled". Acá lo forzamos a YES.
//
// EXPERIMENTAL: vive en código Swift de WhatsApp. Por eso:
//  - Viene APAGADO de fábrica (llave "status_grid").
//  - Se revisa la llave EN VIVO en cada llamada: si lo apagás, vuelve
//    al comportamiento original sin reinstalar.
//  - Si WhatsApp se cierra al abrir con esto prendido, apagá la llave
//    (o reinstalá el build anterior) y lo seguimos afinando.
// =====================================================================

static BOOL AZATrayOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"status_grid"];
}

static SEL _selEnabled;
static SEL _selCache;

// Reemplaza una implementación bool por una que devuelve YES si el
// interruptor está prendido; si no, llama a la original.
static void AZASwizzleReturnYES(Class c, SEL sel) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    const char *enc = method_getTypeEncoding(m);
    if (!enc || enc[0] != 'B') return;   // solo métodos que devuelven BOOL
    IMP origImp = method_getImplementation(m);
    IMP newImp = imp_implementationWithBlock(^BOOL(id selfRef) {
        if (AZATrayOn()) return YES;
        return ((BOOL (*)(id, SEL))origImp)(selfRef, sel);
    });
    method_setImplementation(m, newImp);
}

%ctor {
    _selEnabled = NSSelectorFromString(@"isStatusInChatsEnabled");
    _selCache   = NSSelectorFromString(@"cacheStatusInChatsEnabled");

    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    if (!all) return;
    for (unsigned int i = 0; i < n; i++) {
        Class c = all[i];
        const char *nm = class_getName(c);
        if (!nm) continue;
        // Solo tocar clases de WhatsApp relacionadas a "StatusInChats"
        if (!strstr(nm, "StatusInChats") && !strstr(nm, "ChatListStatus")) continue;

        // métodos de instancia
        AZASwizzleReturnYES(c, _selEnabled);
        AZASwizzleReturnYES(c, _selCache);
        // métodos de clase (en la metaclase)
        Class meta = object_getClass((id)c);
        AZASwizzleReturnYES(meta, _selEnabled);
        AZASwizzleReturnYES(meta, _selCache);
    }
    free(all);
}
