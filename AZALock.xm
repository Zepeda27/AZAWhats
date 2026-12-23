#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import "AZAIntruder.h"
#import "AZAGuest.h"

// =====================================================================
// AZAWhats — Bloqueo con Face ID + Desenfocar al salir
// Evita el BUCLE: solo re-bloquea cuando WhatsApp se va al fondo de
// verdad (DidEnterBackground), no cuando aparece el propio Face ID.
// Llaves: faceid, blur_on_exit.
// =====================================================================

static BOOL AZAOn(NSString *k) { return [[NSUserDefaults standardUserDefaults] boolForKey:k]; }

static UIView *gCover = nil;
static BOOL gAuthing = NO;
static BOOL gNeedsAuth = YES;       // arranque en frío necesita auth
static BOOL gAuthAttempted = NO;    // ya intentamos en esta vuelta
static LAContext *gCtx = nil;

static void AZAAuthenticate(void);

@interface AZALockTapper : NSObject
+ (instancetype)shared;
@end
@implementation AZALockTapper
+ (instancetype)shared { static AZALockTapper *s; static dispatch_once_t t;
    dispatch_once(&t, ^{ s = [AZALockTapper new]; }); return s; }
- (void)tapped { if (!gAuthing) { gAuthAttempted = YES; AZAAuthenticate(); } }
@end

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
        v.userInteractionEnabled = YES;
        UILabel *l = [[UILabel alloc] initWithFrame:v.bounds];
        l.autoresizingMask = v.autoresizingMask;
        l.textAlignment = NSTextAlignmentCenter;
        l.textColor = [UIColor whiteColor];
        l.numberOfLines = 2;
        l.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
        l.tag = 7788;
        [v.contentView addSubview:l];
        UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc]
            initWithTarget:[AZALockTapper shared] action:@selector(tapped)];
        [v addGestureRecognizer:g];
        gCover = v;
    }
    UILabel *l = [gCover viewWithTag:7788];
    l.text = withLock ? @"AZAWhats 🔒\nToca para desbloquear" : @"AZAWhats";
    l.frame = w.bounds;
    gCover.frame = w.bounds;
    [w addSubview:gCover];
    [w bringSubviewToFront:gCover];
}

static void AZAHideCover(void) { [gCover removeFromSuperview]; }

static void AZAAuthenticate(void) {
    if (gAuthing) return;
    gAuthing = YES;
    gCtx = [LAContext new];
    gCtx.localizedFallbackTitle = @"Usar código";
    NSError *e = nil;
    if ([gCtx canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&e]) {
        [gCtx evaluatePolicy:LAPolicyDeviceOwnerAuthentication
             localizedReason:@"Desbloquear AZAWhats"
                       reply:^(BOOL ok, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                gAuthing = NO;
                if (ok) { gNeedsAuth = NO; AZAHideCover(); AZAGuestOwner(); AZAIntruderReport(); }
                // Falló, o vio que no podía y canceló. Si fue iOS quien quitó la pantalla, no
                else if (err.code == LAErrorAuthenticationFailed || err.code == LAErrorUserCancel) AZAIntruderSnap();
                // si falla, la tapa queda; el usuario toca para reintentar
            });
        }];
    } else {
        gAuthing = NO;
        gNeedsAuth = NO;
        AZAHideCover();   // sin biometría disponible, no bloquear
    }
}

%ctor {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSOperationQueue *mq = [NSOperationQueue mainQueue];

    // Al irse al multitask: mostrar desenfoque (para el snapshot).
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:mq
                usingBlock:^(NSNotification *n) {
        if (AZAOn(@"faceid") || AZAOn(@"blur_on_exit")) AZAShowCover(AZAOn(@"faceid") && gNeedsAuth);
    }];

    // Se fue al FONDO de verdad (no por el prompt de Face ID): re-armar bloqueo.
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:mq
                usingBlock:^(NSNotification *n) {
        if (AZAOn(@"faceid")) { gNeedsAuth = YES; gAuthAttempted = NO; }
        if (AZAOn(@"faceid") || AZAOn(@"blur_on_exit")) AZAShowCover(AZAOn(@"faceid"));
    }];

    // Volvió a estar activa.
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:mq
                usingBlock:^(NSNotification *n) {
        if (AZAOn(@"faceid") && gNeedsAuth) {
            AZAShowCover(YES);
            if (!gAuthAttempted && !gAuthing) { gAuthAttempted = YES; AZAAuthenticate(); }
        } else {
            AZAHideCover();   // sin bloqueo o ya desbloqueado → quitar desenfoque
        }
    }];
}
