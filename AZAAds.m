#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Bloquear anuncios de Meta (block_ads)
// WhatsApp pregunta antes de pedir o mostrar un anuncio en Estados y Canales
// (WAMO.WAMOGatingManager). Con la opción prendida, la respuesta es que no.
// (revisado en WhatsApp 26.49.75)
// =====================================================================

static BOOL AZAOff(void) { return AZAPrefOn(@"block_ads"); }

static int AZABlock(Class c, const char *name, BOOL blocked) {
    SEL s = sel_registerName(name);
    Method m = class_getInstanceMethod(c, s);
    const char *t = m ? method_getTypeEncoding(m) : NULL;
    IMP to = NULL, was = m ? method_getImplementation(m) : NULL;
    if (t && !strcmp(t, "B16@0:8"))
        to = imp_implementationWithBlock(^BOOL(id me) { return AZAOff() ? blocked : ((BOOL (*)(id, SEL))was)(me, s); });
    else if (t && !strcmp(t, "B24@0:8q16"))
        to = imp_implementationWithBlock(^BOOL(id me, long long n) { return AZAOff() ? blocked : ((BOOL (*)(id, SEL, long long))was)(me, s, n); });
    if (!to) return 0;
    if (!class_addMethod(c, s, to, t)) method_setImplementation(class_getInstanceMethod(c, s), to);
    return 1;
}

__attribute__((constructor)) static void AZAAdsLoad(void) {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ @"block_ads": @YES }];
    static const char *const asks[] = {
        "isWamoStatusEnabled", "isWamoNewsletterEnabled", "isWamoStatusInHouseAdEnabled", "isSicAdsEligible",
        "shouldFetchStatusOnUpdatesTabOpen", "shouldFetchStatusForUpdatesTabForegroundRefresh", "shouldFetchStatusOnUpdatesStatusListScroll",
        "shouldFetchOnSicTrayExpansion", "shouldFetchOnSicTrayScroll", "shouldFetchOnChatsTabSwitchWithUnseenPogCount:",
        "shouldFetchOnChatsTabAppForegroundWithUnseenPogCount:", "shouldFetchOnAppLaunchWithUnseenPogCount:",
    };
    Class gate = objc_getClass("_TtC4WAMO17WAMOGatingManager"), view = objc_getClass("WAStatusViewerViewController");
    int n = 0, all = sizeof(asks) / sizeof(*asks);
    for (int i = 0; gate && i < all; i++) n += AZABlock(gate, asks[i], NO);
    int slot = view ? AZABlock(view, "adSlotAdsDisabled", YES) : 0;
    AZALog(@"🧩 anuncios: %d de %d, visor=%d, bloquear=%d", n, all, slot, AZAOff());
}
