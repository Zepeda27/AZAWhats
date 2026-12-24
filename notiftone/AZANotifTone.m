// =====================================================================
// AZANotifTone — dylib MÍNIMO que se inyecta SOLO en ServiceExtension.appex
// (la extensión de notificaciones de WhatsApp, clase WANotificationService).
//
// Cuando llega un mensaje con la app cerrada, esta extensión descifra el push y
// arma la notificación. Aquí enganchamos su entrega y, si el usuario activó un
// tono propio en AZAWhats, le cambiamos el sonido al tono elegido.
//
// Sin Substrate: solo runtime de ObjC (method_setImplementation). No tiene nada
// más de AZAWhats, para no arriesgar la extensión.
//
// El tono (archivo .caf) lo instala la app en SU contenedor Library/Sounds, y el
// sistema lo resuelve por nombre al presentar la notificación (el push es de
// WhatsApp). El ajuste (encendido + nombre de archivo) se comparte por el App
// Group del perfil, que esta extensión lee aquí.
// =====================================================================
#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

// SPI de Security para leer el App Group del propio proceso (del perfil firmado)
typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

static void NTLog(NSString *fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    NSLog(@"[AZANotifTone] %@", m);
}

static NSString *AZAGroupId(void) {
    static NSString *cached = nil; static dispatch_once_t once;
    dispatch_once(&once, ^{
        SecTaskRef t = SecTaskCreateFromSelf(NULL);
        if (!t) return;
        CFTypeRef v = SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.security.application-groups"), NULL);
        if (v) {
            if ([(__bridge id)v isKindOfClass:NSArray.class] && [(__bridge NSArray *)v count]) {
                // ordenar para que app y extensión elijan SIEMPRE el mismo grupo
                NSArray *groups = [(__bridge NSArray *)v sortedArrayUsingSelector:@selector(compare:)];
                cached = groups.firstObject;
            }
            CFRelease(v);
        }
        CFRelease(t);
    });
    return cached;
}

static NSUserDefaults *AZAGroupDefaults(void) {
    NSString *g = AZAGroupId();
    return g ? [[NSUserDefaults alloc] initWithSuiteName:g] : nil;
}

// Deja constancia (en el grupo) de que la extensión actuó, para que la app lo muestre
static void AZANoteNSE(NSString *status, NSString *tone) {
    NSUserDefaults *d = AZAGroupDefaults();
    if (!d) return;
    [d setObject:@([NSDate date].timeIntervalSince1970) forKey:@"notif_tone_nse_at"];
    [d setObject:(status ?: @"?") forKey:@"notif_tone_nse_status"];
    if (tone) [d setObject:tone forKey:@"notif_tone_nse_tone"];
}

// Nombre del tono activo (y lo deja en el Library/Sounds de ESTA extensión), o nil si apagado.
// El sistema resuelve el sonido por nombre en el contenedor del proceso; copiamos el archivo
// compartido (del App Group) al Library/Sounds de la extensión para que lo encuentre.
static NSString *AZAActiveTone(void) {
    NSUserDefaults *d = AZAGroupDefaults();
    if (!d || ![d boolForKey:@"notif_tone_on"]) return nil;
    NSString *name = [d stringForKey:@"notif_tone_file"];
    if (!name.length) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *gid = AZAGroupId();
    NSURL *c = gid ? [fm containerURLForSecurityApplicationGroupIdentifier:gid] : nil;
    NSString *src = c ? [[c.path stringByAppendingPathComponent:@"AZATones"] stringByAppendingPathComponent:name] : nil;
    if (src && [fm fileExistsAtPath:src]) {
        NSString *sounds = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Sounds"];
        [fm createDirectoryAtPath:sounds withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *dst = [sounds stringByAppendingPathComponent:name];
        NSNumber *ss = [fm attributesOfItemAtPath:src error:nil][NSFileSize];
        NSNumber *ds = [fm attributesOfItemAtPath:dst error:nil][NSFileSize];
        if (!ds || ![ss isEqual:ds]) { [fm removeItemAtPath:dst error:nil]; [fm copyItemAtPath:src toPath:dst error:nil]; }
    }
    return name;
}

// ---- gancho de -[WANotificationService didReceiveNotificationRequest:withContentHandler:] ----
static void (*oDidRecv)(id, SEL, UNNotificationRequest *, void (^)(UNNotificationContent *));
static void nDidRecv(id self, SEL _cmd, UNNotificationRequest *req, void (^handler)(UNNotificationContent *)) {
    NSString *tone = AZAActiveTone();
    if (!tone) { oDidRecv(self, _cmd, req, handler); return; }
    void (^wrapped)(UNNotificationContent *) = ^(UNNotificationContent *content) {
        UNNotificationContent *out = content;
        @try {
            if ([content isKindOfClass:UNNotificationContent.class]) {
                UNMutableNotificationContent *mc = [content mutableCopy];
                if (mc) { mc.sound = [UNNotificationSound soundNamed:tone]; out = mc; }
            }
            AZANoteNSE(@"ok", tone);
        } @catch (__unused NSException *e) { out = content; AZANoteNSE(@"excepción", tone); }
        handler(out);
    };
    oDidRecv(self, _cmd, req, wrapped);
}

__attribute__((constructor))
static void AZANotifToneLoad(void) {
    Class c = objc_getClass("WANotificationService");
    SEL s = @selector(didReceiveNotificationRequest:withContentHandler:);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) { NTLog(@"no encontré WANotificationService didReceive… (grupo=%@)", AZAGroupId()); AZANoteNSE(@"sin-clase", nil); return; }
    oDidRecv = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)nDidRecv);
    NTLog(@"enganchado. grupo=%@", AZAGroupId());
    AZANoteNSE(@"cargado", nil);
}
