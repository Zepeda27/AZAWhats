#import "AZAAwake.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Revisar con WhatsApp cerrado (background_mode)
// Por qué no llegan los avisos con WhatsApp cerrado: el servidor de WhatsApp los manda a la app
// que se llama net.whatsapp.WhatsApp. Firmada con otro nombre, Apple no los puede entregar.
// Lo que sí hay: iOS deja que una app pida "despiértame un momento". WhatsApp ya trae esa tarea
// (com.whatsapp.background_fetch): se conecta, recibe y avisa. Pero la pide con mucho margen y la
// da por terminada apenas conecta. Aquí se pide para cuanto antes y se le dan unos segundos más
// para que entren los mensajes. Cuándo despierta lo decide iOS; no se usa audio ni ubicación.
// (clase WABackgroundFetchTask, revisada en WhatsApp 26.49.75)
// =====================================================================

static NSString *const kWakes = @"aza_wakes";
enum { kSoon = 5 * 60, kStay = 20 };                               // pedirla para dentro de 5 min; quedarse 20 s (iOS da unos 30)

static void AZAWoke(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableArray *a = [([d arrayForKey:kWakes] ?: @[]) mutableCopy];
    [a addObject:NSDate.date];
    while (a.count > 200) [a removeObjectAtIndex:0];
    [d setObject:a forKey:kWakes];
}
NSString *AZAAwakeText(void) {
    if (!AZAPrefSet(@"background_mode")) return nil;
    int today = 0;
    NSDate *last = nil;
    for (NSDate *x in [NSUserDefaults.standardUserDefaults arrayForKey:kWakes]) if ([x isKindOfClass:NSDate.class]) { last = x; if ([NSCalendar.currentCalendar isDateInToday:x]) today++; }
    if (!last) return [AZATheme t:@"iOS todavía no lo ha despertado" en:@"iOS hasn't woken it up yet"];
    NSString *at = [NSDateFormatter localizedStringFromDate:last dateStyle:today ? NSDateFormatterNoStyle : NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    return [NSString stringWithFormat:[AZATheme t:@"Hoy iOS lo despertó %d %@ · última: %@" en:@"Woken up %d %@ today · last: %@"], today, today == 1 ? [AZATheme t:@"vez" en:@"time"] : [AZATheme t:@"veces" en:@"times"], at];
}

static char kTurn;
static NSDate *(*oWhen)(id, SEL);
static NSDate *nWhen(id self, SEL _cmd) {
    NSDate *d = oWhen(self, _cmd);                                 // nil: cuanto antes
    if (!d || !AZAPrefOn(@"background_mode")) return d;
    return [d earlierDate:[NSDate dateWithTimeIntervalSinceNow:kSoon]];
}
static void (*oRun)(id, SEL), (*oCancel)(id, SEL), (*oConnected)(id, SEL);
static void nRun(id self, SEL _cmd) {
    if (AZAPrefOn(@"background_mode")) { AZAWoke(); AZALog(@"🌙 iOS despertó WhatsApp para revisar"); }
    objc_setAssociatedObject(self, &kTurn, NSObject.new, OBJC_ASSOCIATION_RETAIN);
    oRun(self, _cmd);
}
static void nCancel(id self, SEL _cmd) {                            // iOS dijo que ya
    objc_setAssociatedObject(self, &kTurn, nil, OBJC_ASSOCIATION_RETAIN);
    oCancel(self, _cmd);
}
static void nConnected(id self, SEL _cmd) {                         // conectó: aquí WhatsApp da la tarea por terminada
    id turn = objc_getAssociatedObject(self, &kTurn);
    if (!turn || !AZAPrefOn(@"background_mode")) { oConnected(self, _cmd); return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) { oConnected(self, _cmd); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(self, &kTurn) != turn) return;     // ya la cortó iOS, o es otra vuelta
            objc_setAssociatedObject(self, &kTurn, nil, OBJC_ASSOCIATION_RETAIN);
            AZALog(@"🌙 revisión terminada");
            oConnected(self, _cmd);
        });
    });
}

__attribute__((constructor)) static void AZAAwakeLoad(void) {
    Class c = objc_getClass("WABackgroundFetchTask");
    struct { const char *sel, *types; void *to; void **old; } h[] = {
        { "earliestBeginDate", "@16@0:8", (void *)nWhen, (void **)&oWhen },
        { "run", "v16@0:8", (void *)nRun, (void **)&oRun },
        { "cancel", "v16@0:8", (void *)nCancel, (void **)&oCancel },
        { "xmppConnectionIsConnected", "v16@0:8", (void *)nConnected, (void **)&oConnected },
    };
    for (int i = 0; i < 4; i++) {
        Method m = c ? class_getInstanceMethod(c, sel_registerName(h[i].sel)) : NULL;
        if (!m || strcmp(method_getTypeEncoding(m) ?: "", h[i].types)) { AZALog(@"🌙 segundo plano: esta versión de WhatsApp es distinta"); return; }
    }
    for (int i = 0; i < 4; i++) {
        Method m = class_getInstanceMethod(c, sel_registerName(h[i].sel));
        *h[i].old = (void *)method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)h[i].to, h[i].types)) method_setImplementation(m, (IMP)h[i].to);
    }
}
