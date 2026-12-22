#import <UIKit/UIKit.h>
#import <SafariServices/SafariServices.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Modo pánico por gesto · Abrir links dentro de WhatsApp
// (puntos revisados en WhatsApp 26.49.75: WAApplication)
// =====================================================================

static UIWindowScene *AZAScene3(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)s;
    return nil;
}

// ---------------------------------------------------------------------
// Modo pánico (panic_gesture): agitar el iPhone tapa la pantalla y manda
// WhatsApp al fondo. Con Face ID activado, al volver pide desbloquear.
// ---------------------------------------------------------------------
static UIWindow *gPanicWindow = nil;
static void (*gMotionOrig)(id, SEL, NSInteger, id) = NULL;
static void AZAMotionEnded(id self, SEL _cmd, NSInteger motion, id event) {
    if (motion != UIEventSubtypeMotionShake || !AZAPrefOn(@"panic_gesture")) {
        gMotionOrig(self, _cmd, motion, event);
        return;
    }
    UIWindowScene *scene = AZAScene3();
    if (!scene || gPanicWindow) return;
    gPanicWindow = [[UIWindow alloc] initWithWindowScene:scene];   // también tapa la vista de apps abiertas
    gPanicWindow.windowLevel = UIWindowLevelAlert + 10;
    gPanicWindow.rootViewController = [UIViewController new];
    gPanicWindow.rootViewController.view.backgroundColor = [AZATheme background];
    gPanicWindow.hidden = NO;
    SEL home = NSSelectorFromString(@"suspend");
    if ([self respondsToSelector:home]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self performSelector:home];
        #pragma clang diagnostic pop
    }
    AZALog(@"🫥 modo pánico");
    // Por si iOS no la mandó al fondo: no dejar la pantalla tapada
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (AZAScene3()) { gPanicWindow.hidden = YES; gPanicWindow = nil; }
    });
}

// ---------------------------------------------------------------------
// Abrir links en WhatsApp (open_links): las páginas web se abren en el
// navegador integrado en vez de saltar a Safari.
// ---------------------------------------------------------------------
static BOOL AZAIsWebPage(NSURL *u) {
    NSString *sch = u.scheme.lowercaseString, *host = u.host.lowercaseString;
    if (!host.length || !([sch isEqualToString:@"http"] || [sch isEqualToString:@"https"])) return NO;
    // Estos los maneja mejor su propia app
    for (NSString *h in @[@"wa.me", @"whatsapp.com", @"t.me", @"telegram.me", @"maps.apple.com",
                          @"apps.apple.com", @"itunes.apple.com", @"testflight.apple.com"])
        if ([host isEqualToString:h] || [host hasSuffix:[@"." stringByAppendingString:h]]) return NO;
    if ([u.path.lowercaseString hasPrefix:@"/zepeda27/azawhats"]) return NO;   // descargas de AZAWhats
    return YES;
}
static UIViewController *AZATopVC(void) {
    UIWindow *key = nil;
    for (UIWindow *w in AZAScene3().windows) if (w.isKeyWindow) key = w;
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return (vc.viewIfLoaded.window && !vc.isBeingDismissed && !vc.isBeingPresented) ? vc : nil;
}
static void (*gOpenOrig)(id, SEL, NSURL *, NSDictionary *, void (^)(BOOL)) = NULL;
static void AZAOpenURL(id self, SEL _cmd, NSURL *url, NSDictionary *opts, void (^done)(BOOL)) {
    if ([NSThread isMainThread] && [url isKindOfClass:NSURL.class] && AZAPrefOn(@"open_links") && AZAIsWebPage(url)) {
        UIViewController *top = AZATopVC();
        if (top && !top.presentedViewController && ![top isKindOfClass:UIAlertController.class]) {
            SFSafariViewController *web = [[SFSafariViewController alloc] initWithURL:url];
            [top presentViewController:web animated:YES completion:nil];
            if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(YES); });
            return;
        }
    }
    gOpenOrig(self, _cmd, url, opts, done);
}

// ---------------------------------------------------------------------
// Antes varios interruptores se podían prender sin hacer nada. Una sola vez,
// apagamos los que apenas ahora funcionan (y los pendientes) para que nada
// se active sin que la persona lo haya decidido.
// ---------------------------------------------------------------------
static void AZAResetOldPlaceholders(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d boolForKey:@"aza_reset_109"]) return;
    [d setBool:YES forKey:@"aza_reset_109"];
    [d removeObjectForKey:@"panic_gesture"];
    [d removeObjectForKey:@"open_links"];
    for (NSString *k in AZAPendingKeys()) [d removeObjectForKey:k];
}

static BOOL AZASwap3(NSString *sel, IMP repl, void **orig) {
    if (*orig) return YES;
    Class c = objc_getClass("WAApplication");
    SEL s = NSSelectorFromString(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return NO;
    *orig = (void *)method_getImplementation(m);
    // Si algún día el método solo existe en UIApplication, lo agregamos en WAApplication
    if (!class_addMethod(c, s, repl, method_getTypeEncoding(m))) method_setImplementation(m, repl);
    return YES;
}

%ctor {
    AZAResetOldPlaceholders();
    BOOL a = AZASwap3(@"motionEnded:withEvent:", (IMP)AZAMotionEnded, (void **)&gMotionOrig);
    BOOL b = AZASwap3(@"openURL:options:completionHandler:", (IMP)AZAOpenURL, (void **)&gOpenOrig);
    AZALog(@"🧩 extras3: pánico=%d, links=%d", a, b);
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            if (gPanicWindow) { gPanicWindow.hidden = YES; gPanicWindow = nil; }
        }];
}
