// =====================================================================
// AZAWidget — dylib MÍNIMO (sin Substrate) que se inyecta en la APP y en el
// WidgetExtension.appex de WhatsApp.
//
// WhatsApp guarda los datos del widget en su App Group "group.net.whatsapp.*",
// que NO está en el perfil firmado (no es tuyo). Por eso el contenedor sale nil
// y el widget queda vacío / no aparece.
//
// Aquí REDIRIGIMOS esos grupos de WhatsApp hacia los App Groups del perfil
// (group.<hex>.1 .. .5), dejando el .1 (índice 0) para el tono de notificación.
// Como la app y el widget corren el MISMO mapeo (mismo certificado, mismos
// grupos ordenados), terminan compartiendo el MISMO casillero válido: la app
// escribe ahí y el widget lee de ahí.
//
// Solo runtime de ObjC (method_setImplementation). Nada más de AZAWhats, para
// no arriesgar la app ni la extensión.
// =====================================================================
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// SPI de Security para leer los App Groups del propio proceso (del perfil firmado).
typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

static void WLog(NSString *fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    NSLog(@"[AZAWidget] %@", m);
}

// Todos los App Groups del perfil, ordenados (iguales en app y en la extensión).
static NSArray<NSString *> *AZAGroups(void) {
    static NSArray *cached = nil; static dispatch_once_t once;
    dispatch_once(&once, ^{
        SecTaskRef t = SecTaskCreateFromSelf(NULL);
        if (!t) return;
        CFTypeRef v = SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.security.application-groups"), NULL);
        if (v) {
            if ([(__bridge id)v isKindOfClass:NSArray.class] && [(__bridge NSArray *)v count])
                cached = [(__bridge NSArray *)v sortedArrayUsingSelector:@selector(compare:)];
            CFRelease(v);
        }
        CFRelease(t);
    });
    return cached;
}

// Mapea un App Group de WhatsApp a uno nuestro. Deja el índice 0 (.1) para el tono.
static NSString *AZAMap(NSString *g) {
    if (![g isKindOfClass:NSString.class] || ![g hasPrefix:@"group.net.whatsapp"]) return g;
    NSArray *mine = AZAGroups();
    if (mine.count < 2) return g;   // sin margen (hay que dejar .1 libre): no tocar
    NSUInteger idx;
    if ([g isEqualToString:@"group.net.whatsapp.WhatsApp.shared"])       idx = 1;
    else if ([g isEqualToString:@"group.net.whatsapp.WhatsApp.private"]) idx = 2;
    else if ([g isEqualToString:@"group.net.whatsapp.family"])           idx = 3;
    else if ([g isEqualToString:@"group.net.whatsapp.stickers"])         idx = 4;
    else                                                                 idx = 1;   // cualquier otro → como shared
    if (idx >= mine.count) idx = mine.count - 1;
    return mine[idx];
}

// ---- swizzles de acceso al App Group ----
static NSURL *(*oContainer)(id, SEL, NSString *);
static NSURL *nContainer(id self, SEL _cmd, NSString *g) {
    return oContainer(self, _cmd, AZAMap(g));
}
static id (*oSuite)(id, SEL, NSString *);
static id nSuite(id self, SEL _cmd, NSString *name) {
    return oSuite(self, _cmd, AZAMap(name));
}

static void Swizzle(Class c, SEL s, IMP nIMP, void **old) {
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return;
    *old = (void *)method_getImplementation(m);
    method_setImplementation(m, nIMP);
}

__attribute__((constructor))
static void AZAWidgetLoad(void) {
    // Redirigimos tanto el contenedor de ARCHIVOS como los NSUserDefaults
    // compartidos (initWithSuiteName:). El widget lee el estado de "registrado"
    // de ahí; sin esto sale "Regístrate para usar este widget". Como app y widget
    // usan el mismo mapeo, tras una (posible) re-vinculación el estado queda en el
    // grupo redirigido y el widget ya lo ve.
    Swizzle(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:), (IMP)nContainer, (void **)&oContainer);
    Swizzle(NSUserDefaults.class, @selector(initWithSuiteName:), (IMP)nSuite, (void **)&oSuite);
    NSArray *g = AZAGroups();
    WLog(@"redirección (archivos+defaults) lista. grupos=%lu  shared->%@", (unsigned long)g.count, AZAMap(@"group.net.whatsapp.WhatsApp.shared"));
}
