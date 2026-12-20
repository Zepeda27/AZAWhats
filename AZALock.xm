#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>

// =====================================================================
// AZAWhats — Bloqueo con Face ID + Desenfocar al salir
//  - faceid: al volver a WhatsApp pide Face ID / Touch ID.
//  - blur_on_exit: tapa WhatsApp con desenfoque en el multitask.
// Llaves: faceid, blur_on_exit.
// =====================================================================

static BOOL AZAOn(NSString *k) { return [[NSUserDefaults standardUserDefaults] boolForKey:k]; }

static UIView *gCover = nil;
static BOOL gAuthing = NO;

static UIWindow *AZAKeyWindow(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows)
        if (w.isKeyWindow) return w;
    return [UIApplication sharedApplication].windows.firstObject;
}

static void AZAShowCover(BOOL withLock) {
    UIWindow *w = AZAKeyWindow();
    if (!w) return;
    if (!gCover) {
        UIVisualEffectView *v = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UILabel *l = [[UILabel alloc] initWithFrame:v.bounds];
        l.autoresizingMask = v.autoresizingMask;
        l.textAlignment = NSTextAlignmentCenter;
        l.textColor = [UIColor whiteColor];
        l.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
        l.tag = 7788;
        [v.contentView addSubview:l];
        gCover = v;
    }
    UILabel *l = [gCover viewWithTag:7788];
    l.text = withLock ? @"AZAWhats  🔒" : @"AZAWhats";
    l.frame = w.bounds;
    gCover.frame = w.bounds;
    [w addSubview:gCover];
}

static void AZAHideCover(void) { [gCover removeFromSuperview]; }

static LAContext *gCtx = nil;   // retener el contexto hasta que termine

static void AZAAuthenticate(void) {
    if (gAuthing) return;
    gAuthing = YES;
    gCtx = [LAContext new];     // guardado en estático → no se libera a mitad
    gCtx.localizedFallbackTitle = @"Usar código";
    NSError *e = nil;
    if ([gCtx canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&e]) {
        [gCtx evaluatePolicy:LAPolicyDeviceOwnerAuthentication
             localizedReason:@"Desbloquear AZAWhats"
                       reply:^(BOOL ok, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                gAuthing = NO;
                if (ok) AZAHideCover();   // si falla, la tapa queda
            });
        }];
    } else {
        gAuthing = NO;
        AZAHideCover();   // sin biometría disponible, no bloquear
    }
}

%ctor {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) {
        if (AZAOn(@"blur_on_exit") || AZAOn(@"faceid")) AZAShowCover(AZAOn(@"faceid"));
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) {
        if (AZAOn(@"faceid")) { AZAShowCover(YES); AZAAuthenticate(); }
        else AZAHideCover();
    }];
}
