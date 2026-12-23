#import "AZAGuest.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZAIntruder.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Modo invitado (guest_mode)
// Se elige un chat y WhatsApp se queda en él: no deja volver a la lista, abrir otro chat, ver
// datos del contacto, reenviar, borrar, llamar ni adjuntar. Se puede leer, escribir, y ver las
// fotos de ese chat. Tampoco salen avisos de otras personas mientras tanto.
// Cómo: todo cambio de pantalla en iOS pasa por UINavigationController (o la de WhatsApp) y por
// presentViewController; mientras hay invitado, ahí se frena lo que no esté en la lista permitida.
// Los ganchos se ponen la primera vez que se usa. Se sale con Face ID o el código del iPhone;
// si WhatsApp se cierra a medias, al abrirlo otra vez lo pide antes de enseñar nada.
// Lo que no puede: impedir que salgan de WhatsApp a otra app. Eso lo hace Acceso Guiado, de iOS.
// (nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kGuest = @"aza_guest";                      // está prestado (para cuando WhatsApp se cierra)
extern void AZAFloatHiddenBy(int who, BOOL hide);

@interface NSObject (AZAGuest)
- (id)chatSession;
- (id)chatBar;
@end

static BOOL gLocked;
static __weak UIViewController *gChat;
static UIView *gShield;
static UIWindow *gDoor;
static NSTimer *gBeat;
static int gTurn;

BOOL AZAGuestOn(void) { return gLocked || gDoor; }

#pragma mark - El chat que se ve

static UIViewController *AZASeek(UIViewController *v, Class c, int deep) {
    if (!v || deep > 12) return nil;
    if (v.presentedViewController && !v.presentedViewController.isBeingDismissed) {
        UIViewController *up = AZASeek(v.presentedViewController, c, deep + 1);
        if (up) return up;
    }
    if ([v isKindOfClass:c]) return v.viewIfLoaded.window ? v : nil;
    if ([v isKindOfClass:UITabBarController.class]) return AZASeek(((UITabBarController *)v).selectedViewController, c, deep + 1);
    if ([v isKindOfClass:UINavigationController.class]) return AZASeek(((UINavigationController *)v).topViewController, c, deep + 1);
    for (UIViewController *k in v.childViewControllers.reverseObjectEnumerator) {
        UIViewController *in = AZASeek(k, c, deep + 1);
        if (in) return in;
    }
    return nil;
}
UIViewController *AZAChatOnScreen(NSString **jid) {
    Class c = objc_getClass("WAChatViewController");
    if (!c) return nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            UIViewController *v = w.windowLevel == UIWindowLevelNormal && !w.hidden ? AZASeek(w.rootViewController, c, 0) : nil;
            if (!v) continue;
            if (jid) *jid = [v respondsToSelector:@selector(chatSession)] ? AZAJidText([v chatSession]) : nil;
            return v;
        }
    }
    return nil;
}

#pragma mark - Lo que se frena

static void AZANo(NSString *what) {
    static CFAbsoluteTime last;
    AZALog(@"🙋 invitado: frenado %@", what);
    if (CFAbsoluteTimeGetCurrent() - last < 2) return;
    last = CFAbsoluteTimeGetCurrent();
    AZAToast(@"lock", T(@"Modo invitado", @"Guest mode"), T(@"Solo se puede usar este chat.", @"Only this chat can be used."), nil);
}
// Pantallas que sí: las fotos y documentos de este chat, y el menú de un mensaje
static BOOL AZAFine(UIViewController *v) {
    NSMutableArray *look = [NSMutableArray arrayWithObject:v];
    if ([v isKindOfClass:UINavigationController.class]) [look addObjectsFromArray:((UINavigationController *)v).viewControllers];
    for (UIViewController *x in look) {
        NSString *n = NSStringFromClass(x.class);
        for (NSString *k in @[@"MediaBrowser", @"ContextMenu", @"ReactionsMenu", @"ReactionKeyboard", @"QuickLook", @"QLPreview"]) if ([n containsString:k]) return YES;
    }
    return NO;
}
static void (*oPresent)(id, SEL, UIViewController *, BOOL, id);
static void nPresent(id self, SEL _cmd, UIViewController *v, BOOL a, id done) {
    if (gLocked && v && !AZAFine(v)) { AZANo(NSStringFromClass(v.class)); return; }
    oPresent(self, _cmd, v, a, done);
}

// La navegación. Al armar una pantalla nueva iOS también "empuja" la primera: esa pasa.
// Las fotos se abren encima del chat (a veces presentadas, a veces empujadas): se puede entrar y volver
static BOOL AZAInside(UINavigationController *n) { return gChat && n.topViewController != gChat && [n.viewControllers containsObject:gChat]; }
static BOOL AZAStuck(UINavigationController *n, NSString *what, UIViewController *in, UIViewController *to, BOOL back) {
    if (!gLocked || !n.viewControllers.count) return NO;
    if (in ? AZAFine(in) : to ? to == gChat : back && AZAInside(n)) return NO;
    AZANo(in ? NSStringFromClass(in.class) : what);
    return YES;
}
#define AZAPUSH(NAME, IN, ARGS, PASS) static void (*o##NAME) ARGS; static void n##NAME ARGS { if (!AZAStuck(self, @#NAME, IN, nil, NO)) o##NAME PASS; }
#define AZAPOP(NAME, TO, BACK, ARGS, PASS) static id (*o##NAME) ARGS; static id n##NAME ARGS { return AZAStuck(self, @#NAME, nil, TO, BACK) ? nil : o##NAME PASS; }
AZAPUSH(WPush, v, (id self, SEL _cmd, id v, BOOL a, BOOL b, id c), (self, _cmd, v, a, b, c))
AZAPUSH(WSet, nil, (id self, SEL _cmd, id v), (self, _cmd, v))
AZAPUSH(WSet2, nil, (id self, SEL _cmd, id v, BOOL a), (self, _cmd, v, a))
AZAPUSH(WSet3, nil, (id self, SEL _cmd, id v, BOOL a, id c), (self, _cmd, v, a, c))
AZAPOP(WPop, nil, YES, (id self, SEL _cmd, BOOL a), (self, _cmd, a))
AZAPOP(WPopTo, v, NO, (id self, SEL _cmd, id v, BOOL a), (self, _cmd, v, a))
AZAPOP(WPopTo2, v, NO, (id self, SEL _cmd, id v, BOOL a, BOOL b), (self, _cmd, v, a, b))
AZAPOP(WPopTo3, v, NO, (id self, SEL _cmd, id v, BOOL a, id b), (self, _cmd, v, a, b))
AZAPUSH(Push, v, (id self, SEL _cmd, id v, BOOL a), (self, _cmd, v, a))
AZAPUSH(Set2, nil, (id self, SEL _cmd, id v, BOOL a), (self, _cmd, v, a))
AZAPOP(Pop, nil, YES, (id self, SEL _cmd, BOOL a), (self, _cmd, a))
AZAPOP(PopTo, v, NO, (id self, SEL _cmd, id v, BOOL a), (self, _cmd, v, a))
AZAPOP(PopRoot, nil, NO, (id self, SEL _cmd, BOOL a), (self, _cmd, a))

static BOOL (*oSwipe)(id, SEL, id), (*oInApp)(id, SEL, id), (*oLocal)(id, SEL, id);
static BOOL nSwipe(id self, SEL _cmd, id g) { return gLocked && !AZAInside(self) ? NO : oSwipe(self, _cmd, g); }          // deslizar para volver
static BOOL nInApp(id self, SEL _cmd, id n) { return AZAGuestOn() ? YES : oInApp(self, _cmd, n); }    // "ya lo enseñé": no sale el mensaje de otra persona
static BOOL nLocal(id self, SEL _cmd, id n) { return gLocked && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground ? YES : oLocal(self, _cmd, n); }
static void (*oTab)(id, SEL, NSUInteger), (*oTabVC)(id, SEL, id), (*oTray)(id, SEL), (*oCamera)(id, SEL, id);
static void nTab(id self, SEL _cmd, NSUInteger i) { if (gLocked) AZANo(@"pestaña"); else oTab(self, _cmd, i); }
static void nTabVC(id self, SEL _cmd, id v) { if (gLocked) AZANo(@"pestaña"); else oTabVC(self, _cmd, v); }
static void nTray(id self, SEL _cmd) { if (gLocked) AZANo(@"adjuntar"); else oTray(self, _cmd); }
static void nCamera(id self, SEL _cmd, id b) { if (gLocked) AZANo(@"cámara"); else oCamera(self, _cmd, b); }

// must: sin este no se puede prometer que quede cerrado
typedef struct { const char *cls, *sel, *types; void *to; void **old; BOOL must; } AZAStop;
static BOOL AZAGuestHooks(void) {
    static int state;                                              // 0 sin poner, 1 puestos, -1 no se puede
    if (state) return state > 0;
    AZAStop all[] = {
        { "UIViewController", "presentViewController:animated:completion:", "v36@0:8@16B24@?28", (void *)nPresent, (void **)&oPresent, YES },
        { "UINavigationController", "pushViewController:animated:", "v28@0:8@16B24", (void *)nPush, (void **)&oPush, YES },
        { "UINavigationController", "setViewControllers:animated:", "v28@0:8@16B24", (void *)nSet2, (void **)&oSet2, YES },
        { "UINavigationController", "popViewControllerAnimated:", "@20@0:8B16", (void *)nPop, (void **)&oPop, YES },
        { "UINavigationController", "popToViewController:animated:", "@28@0:8@16B24", (void *)nPopTo, (void **)&oPopTo, YES },
        { "UINavigationController", "popToRootViewControllerAnimated:", "@20@0:8B16", (void *)nPopRoot, (void **)&oPopRoot, YES },
        { "WANavigationController", "pushViewController:animated:canUseCustomTransition:completion:", "v40@0:8@16B24B28@?32", (void *)nWPush, (void **)&oWPush, NO },
        { "WANavigationController", "setViewControllers:", "v24@0:8@16", (void *)nWSet, (void **)&oWSet, NO },
        { "WANavigationController", "setViewControllers:animated:", "v28@0:8@16B24", (void *)nWSet2, (void **)&oWSet2, NO },
        { "WANavigationController", "setViewControllers:animated:completion:", "v36@0:8@16B24@?28", (void *)nWSet3, (void **)&oWSet3, NO },
        { "WANavigationController", "popViewControllerAnimated:", "@20@0:8B16", (void *)nWPop, (void **)&oWPop, NO },
        { "WANavigationController", "popToViewController:animated:", "@28@0:8@16B24", (void *)nWPopTo, (void **)&oWPopTo, NO },
        { "WANavigationController", "popToViewController:animated:canUseCustomTransition:", "@32@0:8@16B24B28", (void *)nWPopTo2, (void **)&oWPopTo2, NO },
        { "WANavigationController", "popUsingCustomTransitionToViewController:animated:mediaForTransition:", "@36@0:8@16B24@28", (void *)nWPopTo3, (void **)&oWPopTo3, NO },
        { "WANavigationController", "gestureRecognizerShouldBegin:", "B24@0:8@16", (void *)nSwipe, (void **)&oSwipe, NO },
        { "WATabBarController", "setSelectedIndex:", "v24@0:8Q16", (void *)nTab, (void **)&oTab, NO },
        { "WATabBarController", "setSelectedViewController:", "v24@0:8@16", (void *)nTabVC, (void **)&oTabVC, NO },
        { "WAMessageNotificationCenter", "tryPresentInAppNotification:", "B24@0:8@16", (void *)nInApp, (void **)&oInApp, YES },
        { "WAMessageNotificationCenter", "presentLocalNotification:", "B24@0:8@16", (void *)nLocal, (void **)&oLocal, NO },
        { "WAChatBar", "openAttachMediaTray", "v16@0:8", (void *)nTray, (void **)&oTray, NO },
        { "WAChatBar", "cameraButtonTapped:", "v24@0:8@16", (void *)nCamera, (void **)&oCamera, NO },
    };
    int n = sizeof(all) / sizeof(*all), put = 0;
    Method m[sizeof(all) / sizeof(*all)];
    for (int i = 0; i < n; i++) {
        Class c = objc_getClass(all[i].cls);
        m[i] = c ? class_getInstanceMethod(c, sel_registerName(all[i].sel)) : NULL;
        if (m[i] && strcmp(method_getTypeEncoding(m[i]) ?: "", all[i].types)) { AZALog(@"🙋 invitado: cambió %s (%s)", all[i].sel, method_getTypeEncoding(m[i])); m[i] = NULL; }
        else if (!m[i]) AZALog(@"🙋 invitado: falta %s", all[i].sel);
        if (!m[i] && all[i].must) { state = -1; return NO; }
    }
    for (int i = 0; i < n; i++) {
        if (!m[i]) continue;
        Class c = objc_getClass(all[i].cls);
        // Se mira otra vez: poner uno en la clase de arriba cambia lo que hereda la de abajo
        Method now = class_getInstanceMethod(c, sel_registerName(all[i].sel));
        *all[i].old = (void *)method_getImplementation(now);
        if (!class_addMethod(c, method_getName(now), (IMP)all[i].to, all[i].types)) method_setImplementation(now, (IMP)all[i].to);
        put++;
    }
    AZALog(@"🙋 invitado: %d de %d puntos", put, n);
    state = 1;
    return YES;
}

#pragma mark - Salir

static BOOL AZACanAsk(void) { return [[LAContext new] canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]; }
static void AZAGuestEnd(void);
static void AZAAskOwner(void) {
    static BOOL asking;
    if (asking) return;
    LAContext *c = [LAContext new];
    if (![c canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]) { AZAGuestEnd(); return; }       // le quitaron el código al iPhone: no dejar a nadie fuera
    asking = YES;
    [c evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:T(@"Salir del modo invitado", @"Leave guest mode") reply:^(BOOL ok, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            asking = NO;
            if (ok) { AZAGuestEnd(); AZAIntruderReport(); }
            else if (e.code == LAErrorAuthenticationFailed || e.code == LAErrorUserCancel) AZAIntruderSnap();
        });
    }];
}

// Tapa los botones de arriba (volver, nombre, llamar). Al seleccionar mensajes ahí va "Cancelar", y en una foto,
// el botón para volver al chat: entonces deja pasar
static BOOL AZAUncovered(void) { return gChat.isEditing || AZAInside(gChat.navigationController); }
@interface AZAShield : UIView
@property (nonatomic, readonly) UIButton *pill;
@end
@implementation AZAShield
- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIColor *ink = AZAInkOn([AZATheme accent]);
    b.backgroundColor = [AZATheme accent];
    b.tintColor = ink;
    [b setImage:[UIImage systemImageNamed:@"lock.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    [b setTitle:T(@"  Invitado", @"  Guest") forState:UIControlStateNormal];
    [b setTitleColor:ink forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.accessibilityLabel = T(@"Salir del modo invitado", @"Leave guest mode");
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    b.layer.cornerRadius = 20; b.layer.cornerCurve = kCACornerCurveContinuous;
    b.translatesAutoresizingMaskIntoConstraints = self.translatesAutoresizingMaskIntoConstraints = NO;
    [b addTarget:self action:@selector(leave) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b];
    [NSLayoutConstraint activateConstraints:@[
        [b.trailingAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.trailingAnchor constant:-10],
        [b.heightAnchor constraintEqualToConstant:40], [b.widthAnchor constraintGreaterThanOrEqualToConstant:112],
    ]];
    _pill = b;
    return self;
}
- (void)leave { AZAAskOwner(); }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return AZAUncovered() ? NO : [super pointInside:p withEvent:e]; }
@end

static void AZADim(UIView *v, BOOL off, int deep) {               // el "+", la cámara y los pagos
    static NSSet *ids;
    if (!ids) ids = [NSSet setWithArray:@[@"ChatBar_AttachMediaButton", @"ChatBar_CameraButton", @"ChatBar_PaymentButton", @"ChatBar_BrazilPixButton"]];
    if (v.accessibilityIdentifier && [ids containsObject:v.accessibilityIdentifier]) { v.userInteractionEnabled = !off; v.alpha = off ? 0.25 : 1; return; }
    if (deep > 0) for (UIView *s in v.subviews) AZADim(s, off, deep - 1);
}
static UIView *AZABarOf(UIViewController *chat) {
    id b = [chat respondsToSelector:@selector(chatBar)] ? [chat chatBar] : nil;
    return [b isKindOfClass:UIView.class] ? b : [b isKindOfClass:UIViewController.class] ? ((UIViewController *)b).viewIfLoaded : nil;
}
static void AZAGestures(UINavigationController *nav, BOOL on) {
    for (NSString *k in @[@"interactivePopGestureRecognizer", @"interactiveContentPopGestureRecognizer"]) {
        SEL s = NSSelectorFromString(k);
        id g = [nav respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(nav, s) : nil;
        if (![g isKindOfClass:UIGestureRecognizer.class]) continue;
        static char kWas;                                          // WhatsApp puede tenerlo ya apagado: al salir queda como estaba
        if (!on && !objc_getAssociatedObject(g, &kWas)) objc_setAssociatedObject(g, &kWas, @(((UIGestureRecognizer *)g).enabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSNumber *was = objc_getAssociatedObject(g, &kWas);
        if (!was) continue;
        ((UIGestureRecognizer *)g).enabled = on && was.boolValue;
        if (on) objc_setAssociatedObject(g, &kWas, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void AZAGuestLock(UIViewController *chat) {
    UINavigationController *nav = chat.navigationController;
    if (gLocked || !nav.viewIfLoaded.window) return;
    if (!AZAGuestHooks()) return;
    gChat = chat;
    [chat.view endEditing:YES];
    AZAShield *s = [AZAShield new];
    [nav.view addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.topAnchor constraintEqualToAnchor:nav.view.topAnchor], [s.leadingAnchor constraintEqualToAnchor:nav.view.leadingAnchor], [s.trailingAnchor constraintEqualToAnchor:nav.view.trailingAnchor],
        [s.bottomAnchor constraintEqualToAnchor:nav.navigationBar.bottomAnchor],
        [s.pill.centerYAnchor constraintEqualToAnchor:nav.navigationBar.centerYAnchor],
    ]];
    gShield = s;
    AZAGestures(nav, NO);
    AZAFloatHiddenBy(4, YES);
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:kGuest];
    gLocked = YES;
    [gBeat invalidate];
    gBeat = [NSTimer timerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) {
        UIViewController *c = gChat;
        UINavigationController *n = c.navigationController;
        if (!c || !n) { AZALog(@"🙋 invitado: el chat ya no está"); AZAGuestEnd(); return; }                     // WhatsApp lo quitó por su cuenta (cerró sesión, por ejemplo)
        gShield.alpha = AZAUncovered() ? 0 : 1;
        if (n.view.subviews.lastObject != gShield) [n.view bringSubviewToFront:gShield];
        AZAGestures(n, AZAInside(n));
        UIView *bar = AZABarOf(c);
        if (bar) AZADim(bar, YES, 9);
    }];
    [NSRunLoop.mainRunLoop addTimer:gBeat forMode:NSRunLoopCommonModes];
    [gBeat fire];
    AZALog(@"🙋 invitado: empieza");
    AZAToast(@"lock", T(@"Listo, ya puedes prestarlo", @"Ready, you can hand it over"), T(@"Solo se abre este chat. Para salir toca \"Invitado\" arriba.", @"Only this chat opens. To leave, tap \"Guest\" at the top."), nil);
}

static void AZAGuestEnd(void) {
    UIViewController *c = gChat;
    BOOL was = gLocked;
    gLocked = NO;
    [gBeat invalidate]; gBeat = nil;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kGuest];
    [gShield removeFromSuperview]; gShield = nil;
    AZAFloatHiddenBy(4, NO);
    if (c.navigationController) AZAGestures(c.navigationController, YES);
    UIView *bar = c ? AZABarOf(c) : nil;
    if (bar) AZADim(bar, NO, 9);
    gChat = nil;
    if (gDoor) { UIWindow *w = gDoor; gDoor = nil; [UIView animateWithDuration:0.25 animations:^{ w.alpha = 0; } completion:^(BOOL f) { w.hidden = YES; }]; }
    AZALog(@"🙋 invitado: termina");
    if (was) AZAToast(@"lock.open", T(@"Saliste del modo invitado", @"You left guest mode"), T(@"Ya tienes todo tu WhatsApp.", @"You have all of WhatsApp again."), nil);
}

#pragma mark - Empezar

static void AZAWaitChat(NSString *jid, NSString *other, int turn, int left) {
    if (turn != gTurn || gLocked) return;
    NSString *now = nil;
    UIViewController *v = AZAChatOnScreen(&now);
    if (v && now && ([now isEqual:jid] || [now isEqual:other]) && !v.navigationController.transitionCoordinator && !v.view.window.rootViewController.presentedViewController) { AZAGuestLock(v); return; }
    if (left <= 0) {
        AZALog(@"🙋 invitado: el chat no se abrió");
        AZAToast(@"exclamationmark.bubble", T(@"No se pudo empezar", @"Couldn't start"), T(@"El chat no se abrió. Prueba otra vez.", @"The chat didn't open. Try again."), nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZAWaitChat(jid, other, turn, left - 1); });
}
void AZAGuestStart(NSString *jid, NSString *other) {
    if (gLocked || !jid.length) return;
    if (!AZACanAsk()) {
        AZAToast(@"lock.slash", T(@"Tu iPhone no tiene código", @"Your iPhone has no passcode"), T(@"El modo invitado se quita con Face ID o el código. Ponle uno en Ajustes.", @"Guest mode is lifted with Face ID or the passcode. Set one in Settings."), nil);
        return;
    }
    if (!AZAGuestHooks()) {
        AZAToast(@"exclamationmark.bubble", T(@"No disponible", @"Not available"), T(@"Esta versión de WhatsApp lo maneja distinto.", @"This WhatsApp version handles it differently."), nil);
        return;
    }
    AZAOpenChat(jid, other, nil);
    int turn = ++gTurn;                                            // un momento para que se cierre el menú, si se empezó desde ahí
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZAWaitChat(jid, other, turn, 48); });
}

#pragma mark - WhatsApp se cerró estando prestado

@interface AZADoorController : UIViewController
@end
@implementation AZADoorController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [AZATheme background];
    UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:44 weight:UIImageSymbolWeightMedium]]];
    i.tintColor = [AZATheme accent];
    UILabel *a = AZAText(T(@"Modo invitado", @"Guest mode"), 24, UIFontWeightBold, UIColor.labelColor);
    UILabel *b = AZAText(T(@"WhatsApp se cerró mientras estaba prestado. Desbloquéalo para volver a tus chats.", @"WhatsApp closed while it was lent out. Unlock it to get back to your chats."), 15, UIFontWeightRegular, UIColor.secondaryLabelColor);
    a.textAlignment = b.textAlignment = NSTextAlignmentCenter;
    b.numberOfLines = 0;
    UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
    [go setTitle:T(@"Desbloquear", @"Unlock") forState:UIControlStateNormal];
    [go setTitleColor:AZAInkOn([AZATheme accent]) forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    go.backgroundColor = [AZATheme accent];
    go.contentEdgeInsets = UIEdgeInsetsMake(13, 34, 13, 34);
    go.layer.cornerRadius = 24;
    [go addTarget:self action:@selector(go) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[i, a, b, go]];
    s.axis = UILayoutConstraintAxisVertical; s.alignment = UIStackViewAlignmentCenter; s.spacing = 14;
    [s setCustomSpacing:28 afterView:b];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [s.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:36], [s.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-36],
    ]];
}
- (void)go { AZAAskOwner(); }
@end

static void AZADoor(UIWindowScene *scene) {
    if (gDoor || gLocked || !scene || ![NSUserDefaults.standardUserDefaults boolForKey:kGuest]) return;
    if (AZAPrefSet(@"faceid") && AZACanAsk()) return;             // el Bloqueo con Face ID ya lo pide (AZALock.xm)
    if (!AZACanAsk()) { [NSUserDefaults.standardUserDefaults removeObjectForKey:kGuest]; return; }
    gDoor = [[UIWindow alloc] initWithWindowScene:scene];
    gDoor.windowLevel = UIWindowLevelAlert + 5;
    gDoor.rootViewController = [AZADoorController new];
    gDoor.hidden = NO;
    AZAGuestHooks();                                               // que tampoco salgan avisos encima
    AZALog(@"🙋 invitado: WhatsApp se había cerrado prestado");
}
void AZAGuestOwner(void) { if (!gLocked && [NSUserDefaults.standardUserDefaults boolForKey:kGuest]) AZAGuestEnd(); }

__attribute__((constructor)) static void AZAGuestLoad(void) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:kGuest]) return;
    for (NSNotificationName n in @[UISceneWillEnterForegroundNotification, UISceneDidActivateNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) {
            if ([x.object isKindOfClass:UIWindowScene.class]) AZADoor(x.object);
        }];
}
