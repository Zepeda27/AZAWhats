#import "AZATabs.h"
#import "AZACards.h"
#import "AZACallRec.h"
#import "AZANotes.h"
#import "AZAVault.h"
#import "AZAWaiting.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <objc/runtime.h>
#import <objc/message.h>

// =====================================================================
// AZAWhats — Personalizar barra inferior (nav_bar)
// WATabBarController arma sus pestañas en un solo lugar (setupTabViewControllers ->
// wa_setViewControllers:selectedIndex:) y después las busca por su pantalla, no por
// un número fijo. Por eso basta con cambiar el orden de esa lista.
//  · Las ocultas siguen vivas. Si un aviso o un botón de WhatsApp necesita una, sale
//    en la barra mientras se usa y se vuelve a ir al pasar a otra.
//  · Chats nunca se oculta.
//  · Los accesos directos no son pantallas: al tocarlos se abre lo suyo.
// (revisado en WhatsApp 26.49.75)
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kOn = @"aza_tabs_on", *const kSeen = @"aza_tabs_seen", *const kBoot = @"aza_tabs_boot";
enum { kMost = 5, kLeast = 2 };                  // con más de 5, iOS inventa una pestaña "Más"

@interface UITabBarController (AZAWhatsApp)
- (NSString *)tabIdentifierForViewController:(UIViewController *)vc;
- (BOOL)selectTabAsUserAction:(UIViewController *)vc;
@end
@interface NSObject (AZAWhatsApp)
- (UINavigationController *)chatListNavigationController;
- (UIViewController *)chatListViewController;
- (void)showAllArchivedChats;
@end

static __weak UITabBarController *gBar;
static NSArray<UIViewController *> *gAll;        // las de WhatsApp, en su orden
static UIViewController *gGuest;                 // una oculta que se está usando
static NSMutableDictionary<NSString *, UIViewController *> *gStubs;
static NSMutableDictionary<NSString *, NSString *> *gBadges;
static BOOL gQuiet;                              // cambios nuestros: que los ganchos no hagan nada
static void AZARun(NSString *key);
extern void AZAOpenSettings(void);               // Tweak.x
extern void AZAFloatHiddenBy(int who, BOOL hide);
static NSString *const kMenu = @"aza.menu";      // los ajustes de AZAWhats
static BOOL gMenuIn;
BOOL AZAMenuInBar(void) { return gMenuIn; }

#pragma mark - Accesos directos

static NSArray<NSArray<NSString *> *> *AZAShortcuts(void) {      // llave, nombre en la barra, nombre completo, icono
    return @[@[kMenu, @"AZAWhats", T(@"Ajustes de AZAWhats", @"AZAWhats settings"), @"AW"],
             @[@"aza.waiting", T(@"Te esperan", @"Waiting"), T(@"Te esperan", @"Waiting for you"), @"bubble.left.and.exclamationmark.bubble.right"],
             @[@"aza.archived", T(@"Archivados", @"Archived"), T(@"Chats archivados", @"Archived chats"), @"archivebox"],
             @[@"aza.notes", T(@"Pendientes", @"To-dos"), T(@"Mis pendientes", @"My to-dos"), @"checklist"],
             @[@"aza.status", T(@"Guardados", @"Saved"), T(@"Estados guardados", @"Saved status"), @"photo.on.rectangle.angled"],
             @[@"aza.calls", T(@"Grabadas", @"Recorded"), T(@"Llamadas grabadas", @"Recorded calls"), @"recordingtape"]];
}
static NSArray<NSString *> *AZAShortcut(NSString *key) {
    for (NSArray *s in AZAShortcuts()) if ([s[0] isEqual:key]) return s;
    return nil;
}
// AW con el engranaje atrás. Dibujado a mano: con texto saldría en la letra que la persona tenga puesta.
// Es de un solo color (la barra lo pinta como los demás); el engranaje va más tenue.
static UIImage *AZAGearAW(void) {
    CGSize box = CGSizeMake(32, 30);
    UIImage *i = [[[UIGraphicsImageRenderer alloc] initWithSize:box] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        const int teeth = 12;
        const CGFloat cx = box.width / 2, cy = box.height / 2, out = 14.6, in = 12.1, step = 2 * M_PI / teeth;
        UIBezierPath *gear = [UIBezierPath bezierPath];
        for (int k = 0; k < teeth * 4; k++) {
            const CGFloat turn[4] = { -0.30, -0.20, 0.20, 0.30 };
            CGFloat t = step * (k / 4) - M_PI_2 + step * turn[k % 4], r = k % 4 == 1 || k % 4 == 2 ? out : in;
            CGPoint p = CGPointMake(cx + r * cos(t), cy + r * sin(t));
            if (k) [gear addLineToPoint:p]; else [gear moveToPoint:p];
        }
        [gear closePath];
        [[UIColor colorWithWhite:0 alpha:0.42] setFill];
        [gear fill];
        const CGFloat w = 20, h = 8.6, x = cx - w / 2, y = cy - h / 2, a = w * 0.42, b = w * 0.52, q = x + w - b;
        UIBezierPath *aw = [UIBezierPath bezierPath];
        [aw moveToPoint:CGPointMake(x, y + h)]; [aw addLineToPoint:CGPointMake(x + a / 2, y)]; [aw addLineToPoint:CGPointMake(x + a, y + h)];
        [aw moveToPoint:CGPointMake(x + a * 0.19, y + h * 0.68)]; [aw addLineToPoint:CGPointMake(x + a * 0.81, y + h * 0.68)];
        [aw moveToPoint:CGPointMake(q, y)]; [aw addLineToPoint:CGPointMake(q + b * 0.25, y + h)]; [aw addLineToPoint:CGPointMake(q + b * 0.5, y + h * 0.18)];
        [aw addLineToPoint:CGPointMake(q + b * 0.75, y + h)]; [aw addLineToPoint:CGPointMake(q + b, y)];
        aw.lineWidth = 2.5; aw.lineCapStyle = kCGLineCapRound; aw.lineJoinStyle = kCGLineJoinRound;
        CGContextSetBlendMode(c.CGContext, kCGBlendModeCopy);     // que no se sume al engranaje
        [UIColor.blackColor setStroke];
        [aw stroke];
    }];
    return [i imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
static UIImage *AZASymbolImage(NSString *name) {
    if ([name isEqual:@"AW"]) return AZAGearAW();
    return [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium]] ?: [UIImage systemImageNamed:@"square"];
}

// Ocupa el lugar en la barra. WhatsApp recorre las pestañas esperando UINavigationController.
@interface AZATabStub : UINavigationController
@property (nonatomic, copy) NSString *key;
@end
@implementation AZATabStub
- (void)viewDidAppear:(BOOL)a {                  // no debería pasar: si iOS la llega a mostrar, volver a Chats
    [super viewDidAppear:a];
    NSString *k = self.key;
    dispatch_async(dispatch_get_main_queue(), ^{ if (gBar.selectedViewController == self) AZARun(k); });
}
@end
static UIViewController *AZAStub(NSString *key) {
    NSArray<NSString *> *s = AZAShortcut(key);
    if (!s) return nil;
    if (!gStubs) gStubs = [NSMutableDictionary dictionary];
    AZATabStub *v = (AZATabStub *)gStubs[key];
    if (!v) {
        v = [[AZATabStub alloc] initWithRootViewController:[UIViewController new]];
        v.key = key;
        BOOL named = NO;                         // si WhatsApp no pone nombres en la barra, estas tampoco
        for (UIViewController *x in gAll) named |= x.tabBarItem.title.length > 0;
        v.tabBarItem = [[UITabBarItem alloc] initWithTitle:named ? s[1] : nil image:AZASymbolImage(s[3]) selectedImage:nil];
        v.tabBarItem.accessibilityLabel = s[2];
        v.tabBarItem.badgeValue = gBadges[key];
        gStubs[key] = v;
    }
    return v;
}
void AZATabsBadge(NSString *key, NSInteger n) {
    if (!gBadges) gBadges = [NSMutableDictionary dictionary];
    gBadges[key] = n > 99 ? @"99+" : n > 0 ? [NSString stringWithFormat:@"%ld", (long)n] : nil;
    gStubs[key].tabBarItem.badgeValue = gBadges[key];
}
BOOL AZATabsHas(NSString *key) { UIViewController *v = gStubs[key]; return v && [gBar.viewControllers containsObject:v]; }

#pragma mark - Orden

static NSArray<NSString *> *AZASaved(NSString *pref) {
    NSArray *a = [PREFS arrayForKey:pref];
    if (!a) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (id x in a) if ([x isKindOfClass:NSString.class] && ![out containsObject:x]) [out addObject:x];
    return out;
}
static id AZAProvider(UITabBarController *t) {
    Ivar v = t ? class_getInstanceVariable(object_getClass(t), "_provider") : NULL;
    return v ? object_getIvar(t, v) : nil;
}
static UIViewController *AZAChats(UITabBarController *t) {
    id p = AZAProvider(t);
    return [p respondsToSelector:@selector(chatListNavigationController)] ? [p chatListNavigationController] : nil;
}
static NSString *AZAKey(UITabBarController *t, UIViewController *vc) {
    id k = [t respondsToSelector:@selector(tabIdentifierForViewController:)] ? [t tabIdentifierForViewController:vc] : nil;
    if ([k isKindOfClass:NSString.class] && [k length]) return k;
    UIViewController *root = [vc isKindOfClass:UINavigationController.class] ? ((UINavigationController *)vc).viewControllers.firstObject : vc;
    return NSStringFromClass((root ?: vc).class);
}
static NSArray<NSString *> *AZAKeys(UITabBarController *t) {     // nil = no se pueden distinguir
    NSMutableArray *k = [NSMutableArray array];
    for (UIViewController *v in gAll) { NSString *s = AZAKey(t, v); if ([k containsObject:s]) return nil; [k addObject:s]; }
    return [gAll containsObject:AZAChats(t)] ? k : nil;
}
// La lista que toca poner; nil = la de WhatsApp, tal cual
static NSArray<UIViewController *> *AZAArrange(UITabBarController *t, UIViewController *guest) {
    NSArray<NSString *> *on = AZASaved(kOn), *seen = AZASaved(kSeen), *keys = on ? AZAKeys(t) : nil;
    if (!keys) return nil;
    UIViewController *chats = AZAChats(t);
    NSMutableArray<UIViewController *> *out = [NSMutableArray array];
    for (NSString *k in on) {
        NSUInteger i = [keys indexOfObject:k];
        UIViewController *v = i != NSNotFound ? gAll[i] : AZAStub(k);
        if (v && ![out containsObject:v]) [out addObject:v];
    }
    for (NSUInteger i = 0; i < gAll.count; i++)  // Chats siempre, y las que WhatsApp agregue después
        if (![out containsObject:gAll[i]] && (gAll[i] == chats || ![seen containsObject:keys[i]])) [out addObject:gAll[i]];
    if (guest && ![out containsObject:guest]) [out addObject:guest];
    for (int pass = 0; pass < 3; pass++)         // si no caben, primero se van los accesos directos (AW de último)
        for (NSInteger i = (NSInteger)out.count - 1; i >= 0 && out.count > kMost; i--) {
            UIViewController *v = out[i];
            BOOL stub = [v isKindOfClass:AZATabStub.class], menu = stub && [((AZATabStub *)v).key isEqual:kMenu];
            if (v != chats && v != guest && v != t.selectedViewController && (pass == 2 || (stub && (pass || !menu)))) [out removeObjectAtIndex:i];
        }
    return out.count < kLeast ? nil : out;
}
static NSString *AZANames(NSArray<UIViewController *> *a) {
    NSMutableArray *n = [NSMutableArray array];
    for (UIViewController *v in a) [n addObject:v.tabBarItem.title.length > 1 ? v.tabBarItem.title : v.tabBarItem.accessibilityLabel ?: @"?"];
    return [n componentsJoinedByString:@" · "];
}
// Con AW en la barra, el botón flotante se esconde
static void AZAMenuState(NSArray<UIViewController *> *w) {
    if (gGuest) return;                          // es por un momento
    gMenuIn = NO;
    for (UIViewController *v in w) gMenuIn |= [v isKindOfClass:AZATabStub.class] && [((AZATabStub *)v).key isEqual:kMenu];
    AZAFloatHiddenBy(2, gMenuIn);
}

static void AZAPut(UITabBarController *t, NSArray<UIViewController *> *w) {
    UIViewController *now = t.selectedViewController;
    gQuiet = YES;
    [UIView performWithoutAnimation:^{
        [t setViewControllers:w animated:NO];
        if (t.selectedViewController != now && [w containsObject:now]) t.selectedViewController = now;
    }];
    gQuiet = NO;
    AZAMenuState(w);
}
static void AZAApply(int tries) {
    UITabBarController *t = gBar;
    if (!t || !gAll) return;
    NSArray *w = AZAArrange(t, gGuest) ?: gAll;
    if ([w isEqualToArray:t.viewControllers]) return;
    UIViewController *chats = AZAChats(t);
    if (![w containsObject:t.selectedViewController] && chats && [t.viewControllers containsObject:chats]) {
        BOOL ok = [t respondsToSelector:@selector(selectTabAsUserAction:)] && [t selectTabAsUserAction:chats];
        if (!ok) t.selectedViewController = chats;
    }
    if (t.transitionCoordinator && tries > 0) {  // a media animación no se cambia la lista
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZAApply(tries - 1); });
        return;
    }
    AZAPut(t, w);
    AZALog(@"🧭 barra: %@", AZANames(w));
}

// WhatsApp va a abrir una pestaña que está oculta: ponerla antes (si no está en la barra, iOS cierra la app)
static void AZAReveal(UITabBarController *t, UIViewController *vc) {
    if (gQuiet || t != gBar || !vc) return;
    UIViewController *v = [vc isKindOfClass:UINavigationController.class] ? vc : vc.navigationController ?: vc;
    if (![gAll containsObject:v] || [t.viewControllers containsObject:v]) return;
    gGuest = v;
    NSArray *w = AZAArrange(t, v) ?: gAll;
    AZAPut(t, w);
    AZALog(@"🧭 barra: sale por un momento %@", AZANames(@[v]));
}
static void AZATidy(UITabBarController *t) {
    if (gQuiet || !gGuest || t != gBar) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!gGuest || gBar.selectedViewController == gGuest) return;
        gGuest = nil;
        AZAApply(4);
    });
}

static void AZABootMark(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    [PREFS setInteger:[PREFS integerForKey:kBoot] + 1 forKey:kBoot];
    [PREFS synchronize];
    void (^ok)(void) = ^{ if ([PREFS integerForKey:kBoot]) [PREFS setInteger:0 forKey:kBoot]; };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ok);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { ok(); }];
}

static void AZARun(NSString *key) {
    UITabBarController *t = gBar;
    UIViewController *chats = AZAChats(t);
    if (!t || !chats) return;
    if ([t.selectedViewController isKindOfClass:AZATabStub.class]) t.selectedViewController = chats;
    if ([key isEqual:kMenu]) { if (!t.presentedViewController) AZAOpenSettings(); return; }
    if ([key isEqual:@"aza.archived"]) {
        id list = [AZAProvider(t) respondsToSelector:@selector(chatListViewController)] ? [AZAProvider(t) chatListViewController] : nil;
        if (![list respondsToSelector:@selector(showAllArchivedChats)]) return;
        if (t.selectedViewController != chats && !([t respondsToSelector:@selector(selectTabAsUserAction:)] && [t selectTabAsUserAction:chats])) t.selectedViewController = chats;
        [(UINavigationController *)chats popToRootViewControllerAnimated:NO];
        [list showAllArchivedChats];
        return;
    }
    UIViewController *vc = [key isEqual:@"aza.notes"] ? [AZANotesController new] : [key isEqual:@"aza.status"] ? [AZAStatusVaultController new] : [key isEqual:@"aza.calls"] ? [AZACallsController new] : [key isEqual:@"aza.waiting"] ? [AZAWaitingController new] : nil;
    if (!vc || t.presentedViewController) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:nav action:NSSelectorFromString(@"dismissAZA")];   // Tweak.x
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [t presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Ganchos

static void (*oSet)(id, SEL, NSArray *, NSUInteger);
static void nSet(UITabBarController *self, SEL _cmd, NSArray *all, NSUInteger i) {
    gBar = self; gAll = [all copy]; gGuest = nil; gStubs = nil;
    NSArray *w = AZAArrange(self, nil);
    AZAMenuState(w);
    if (!w || [w isEqualToArray:all]) { oSet(self, _cmd, all, i); return; }
    AZABootMark();
    NSUInteger j = i < all.count ? [w indexOfObject:all[i]] : NSNotFound;
    if (j == NSNotFound) j = [w indexOfObject:AZAChats(self)];
    AZALog(@"🧭 barra: %@ (de WhatsApp: %@)", AZANames(w), AZANames(all));
    gQuiet = YES;
    oSet(self, _cmd, w, j);
    gQuiet = NO;
}
static void (*oPick)(id, SEL, UIViewController *);
static void nPick(UITabBarController *self, SEL _cmd, UIViewController *vc) { AZAReveal(self, vc); oPick(self, _cmd, vc); AZATidy(self); }
static void (*oIndex)(id, SEL, NSUInteger);
static void nIndex(UITabBarController *self, SEL _cmd, NSUInteger i) { oIndex(self, _cmd, i); AZATidy(self); }
static void (*oOpen)(id, SEL, UIViewController *, BOOL, Class, BOOL, BOOL, id, id);
static void nOpen(UITabBarController *self, SEL _cmd, UIViewController *vc, BOOL pop, Class to, BOOL anim, BOOL dismiss, id action, id done) {
    AZAReveal(self, vc);
    oOpen(self, _cmd, vc, pop, to, anim, dismiss, action, done);
}
static BOOL (*oShould)(id, SEL, UITabBarController *, UIViewController *);
static BOOL nShould(id self, SEL _cmd, UITabBarController *t, UIViewController *vc) {
    if (![vc isKindOfClass:AZATabStub.class]) return oShould(self, _cmd, t, vc);
    NSString *k = ((AZATabStub *)vc).key;
    dispatch_async(dispatch_get_main_queue(), ^{ AZARun(k); });
    return NO;
}
static void (*oDid)(id, SEL, UITabBarController *, UIViewController *);
static void nDid(id self, SEL _cmd, UITabBarController *t, UIViewController *vc) { oDid(self, _cmd, t, vc); AZATidy(t); }

__attribute__((constructor)) static void AZATabsLoad(void) {
    if ([PREFS integerForKey:kBoot] >= 2) {
        [PREFS removeObjectForKey:kBoot]; [PREFS removeObjectForKey:kOn]; [PREFS removeObjectForKey:kSeen];
        AZALog(@"🧭 barra: WhatsApp se cerró dos veces al abrir; vuelve a la normal");
    }
    Class c = objc_getClass("WATabBarController");
    struct { const char *sel, *types; void *to; void **old; } h[] = {
        { "wa_setViewControllers:selectedIndex:", "v32@0:8@16Q24", (void *)nSet, (void **)&oSet },
        { "setSelectedViewController:", "v24@0:8@16", (void *)nPick, (void **)&oPick },
        { "setSelectedIndex:", "v24@0:8Q16", (void *)nIndex, (void **)&oIndex },
        { "selectViewController:shouldPopViewControllers:popToViewControllerOfClass:animated:dismissPresentedVC:actionBlock:completion:", "v60@0:8@16B24#28B36B40@?44@?52", (void *)nOpen, (void **)&oOpen },
        { "tabBarController:shouldSelectViewController:", "B32@0:8@16@24", (void *)nShould, (void **)&oShould },
        { "tabBarController:didSelectViewController:", "v32@0:8@16@24", (void *)nDid, (void **)&oDid },
    };
    const int n = sizeof(h) / sizeof(*h);
    for (int i = 0; i < n; i++) {                // o todos o ninguno
        Method m = c ? class_getInstanceMethod(c, sel_registerName(h[i].sel)) : NULL;
        if (!m || strcmp(method_getTypeEncoding(m) ?: "", h[i].types)) { AZALog(@"🧭 barra: esta versión de WhatsApp es distinta (%s)", c ? h[i].sel : "clase"); return; }
    }
    for (int i = 0; i < n; i++) {
        SEL s = sel_registerName(h[i].sel);
        Method m = class_getInstanceMethod(c, s);
        *h[i].old = (void *)method_getImplementation(m);
        if (!class_addMethod(c, s, (IMP)h[i].to, h[i].types)) method_setImplementation(m, (IMP)h[i].to);
    }
}

#pragma mark - Pantalla

// ¿Es un dibujo de un solo color? (la foto de "Tú" no)
static BOOL AZAFlat(UIImage *img) {
    enum { N = 16 };
    uint8_t px[N * N * 4] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, N, N, 8, N * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!c) return NO;
    UIGraphicsPushContext(c);
    [img drawInRect:CGRectMake(0, 0, N, N)];
    UIGraphicsPopContext();
    CGContextRelease(c);
    int lo[3] = {255, 255, 255}, hi[3] = {0, 0, 0};
    for (int i = 0; i < N * N; i++) {
        int a = px[i * 4 + 3];
        if (a < 100) continue;
        for (int k = 0; k < 3; k++) { int v = MIN(255, px[i * 4 + k] * 255 / a); lo[k] = MIN(lo[k], v); hi[k] = MAX(hi[k], v); }
    }
    return hi[0] - lo[0] < 48 && hi[1] - lo[1] < 48 && hi[2] - lo[2] < 48;
}

@interface AZATabsController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation AZATabsController {
    UITableView *_table;
    NSArray<NSString *> *_keys;                  // las de WhatsApp; nil = no se puede cambiar
    NSMutableArray<NSString *> *_on, *_off;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Barra inferior", @"Bottom bar");
    _table = AZACardTable(self, 20);
    _table.editing = YES;                        // siempre con las manijas para arrastrar
    _table.allowsSelectionDuringEditing = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.counterclockwise"]
                                                                              style:UIBarButtonItemStylePlain target:self action:@selector(reset)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = T(@"Volver a la original", @"Back to original");
    [self load];
}
- (void)load {
    UITabBarController *t = gBar;
    _keys = t ? AZAKeys(t) : nil;
    _on = [NSMutableArray array]; _off = [NSMutableArray array];
    for (UIViewController *v in _keys ? (AZAArrange(t, nil) ?: gAll) : @[])
        [_on addObject:[v isKindOfClass:AZATabStub.class] ? ((AZATabStub *)v).key : AZAKey(t, v)];
    for (NSString *k in _keys) if (![_on containsObject:k]) [_off addObject:k];
    for (NSArray *s in AZAShortcuts()) if (_keys && ![_on containsObject:s[0]]) [_off addObject:s[0]];
    self.navigationItem.rightBarButtonItem.enabled = AZASaved(kOn) != nil;
    [_table reloadData];
}
- (void)save {
    [PREFS setObject:[_on copy] forKey:kOn];
    [PREFS setObject:_keys forKey:kSeen];
    self.navigationItem.rightBarButtonItem.enabled = YES;
    gGuest = nil;
    AZAApply(4);
}
- (void)reset {
    [PREFS removeObjectForKey:kOn]; [PREFS removeObjectForKey:kSeen];
    gGuest = nil;
    AZAApply(4);
    [self load];
}
- (UIViewController *)tab:(NSString *)k { NSUInteger i = [_keys indexOfObject:k]; return i != NSNotFound && i < gAll.count ? gAll[i] : nil; }
- (BOOL)isChats:(NSString *)k { UIViewController *v = [self tab:k]; return v && v == AZAChats(gBar); }
- (NSString *)name:(NSString *)k full:(BOOL)full {
    NSArray<NSString *> *s = AZAShortcut(k);
    if (s) return full ? s[2] : s[1];
    UITabBarItem *i = [self tab:k].tabBarItem;
    return i.title.length ? i.title : i.accessibilityLabel.length ? i.accessibilityLabel : k;
}
- (UIView *)picture:(NSString *)k size:(CGFloat)size color:(UIColor *)color {
    NSArray<NSString *> *s = AZAShortcut(k);
    UITabBarItem *i = [self tab:k].tabBarItem;
    UIImage *img = s ? AZASymbolImage(s[3]) : i.image ?: i.selectedImage ?: AZASymbolImage(@"square");
    if (!s && AZAFlat(img)) img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];     // los de WhatsApp vienen ya pintados de oscuro
    UIImageView *v = [[UIImageView alloc] initWithImage:img];
    v.contentMode = UIViewContentModeScaleAspectFit; v.tintColor = color;
    [NSLayoutConstraint activateConstraints:@[[v.widthAnchor constraintEqualToConstant:size], [v.heightAnchor constraintEqualToConstant:size]]];
    return v;
}

#pragma mark Tabla

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _keys ? 3 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : s == 1 ? _on.count : _off.count; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (UIStackView *)head:(NSInteger)s {
    return AZAStack(UILayoutConstraintAxisVertical, 2, @[
        AZAText(s == 1 ? T(@"En la barra", @"In the bar") : T(@"Fuera de la barra", @"Not in the bar"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText(s == 1 ? T(@"Arrastra para cambiar el orden. Caben 5.", @"Drag to reorder. Up to 5 fit.")
                       : T(@"Siguen funcionando. Si un aviso necesita una, sale mientras la usas.", @"They keep working. If a notification needs one, it shows while you use it."), 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]);
}
// Se mide a mano: con la altura automática el título salía cortado
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {
    if (!s) return 8;
    CGFloat w = MAX(200, t.bounds.size.width - 2 * MAX(16, t.layoutMargins.left) - 32);
    return ceil([[self head:s] systemLayoutSizeFittingSize:CGSizeMake(w, 0) withHorizontalFittingPriority:UILayoutPriorityRequired
                                     verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height) + 30;
}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    UIView *h = [UIView new];
    if (!s) return h;
    UIStackView *v = [self head:s];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [h addSubview:v];
    [NSLayoutConstraint activateConstraints:@[[v.bottomAnchor constraintEqualToAnchor:h.bottomAnchor constant:-8],
        [v.leadingAnchor constraintEqualToAnchor:h.leadingAnchor constant:16], [v.trailingAnchor constraintEqualToAnchor:h.trailingAnchor constant:-16]]];
    return h;
}
- (UITableViewCell *)previewCell {
    if (!_keys) return AZACardRow(@"exclamationmark.triangle", UIColor.systemOrangeColor, T(@"No se pudo leer la barra", @"Couldn't read the bar"), UIColor.labelColor, nil,
        T(@"Esta versión de WhatsApp la arma distinto. Mándame el informe desde AZA › Registro.", @"This WhatsApp version builds it differently. Send the log from AZA › Diagnostics."), nil);
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *k in _on) {
        BOOL sel = [self isChats:k];
        UIColor *c = sel ? [AZATheme accent] : UIColor.labelColor;
        UILabel *n = AZAText([self name:k full:NO], 10, UIFontWeightSemibold, c);
        n.numberOfLines = 1; n.textAlignment = NSTextAlignmentCenter; n.adjustsFontSizeToFitWidth = YES; n.minimumScaleFactor = 0.7;
        UIStackView *v = AZAStack(UILayoutConstraintAxisVertical, 3, @[[self picture:k size:24 color:c], n]);
        v.alignment = UIStackViewAlignmentCenter;
        v.layoutMargins = UIEdgeInsetsMake(5, 2, 4, 2); v.layoutMarginsRelativeArrangement = YES;
        if (sel) { v.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.10]; v.layer.cornerRadius = 25; }
        [items addObject:v];
    }
    UIStackView *pill = AZAStack(UILayoutConstraintAxisHorizontal, 0, items);
    pill.distribution = UIStackViewDistributionFillEqually; pill.alignment = UIStackViewAlignmentFill;
    pill.layoutMargins = UIEdgeInsetsMake(4, 4, 4, 4); pill.layoutMarginsRelativeArrangement = YES;
    pill.backgroundColor = [AZATheme background];
    pill.layer.cornerRadius = 29; pill.layer.borderWidth = 0.5; pill.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.35].CGColor;
    [pill.heightAnchor constraintEqualToConstant:58].active = YES;
    UIView *all = pill;
    if (AZAPrefOn(@"aw_tab") && ![_on containsObject:kMenu]) {
        UILabel *aw = AZAText(@"AW", 18, UIFontWeightHeavy, UIColor.labelColor);
        aw.textAlignment = NSTextAlignmentCenter; aw.backgroundColor = pill.backgroundColor; aw.clipsToBounds = YES;
        aw.layer.cornerRadius = 29; aw.layer.borderWidth = 0.5; aw.layer.borderColor = pill.layer.borderColor;
        [NSLayoutConstraint activateConstraints:@[[aw.widthAnchor constraintEqualToConstant:58], [aw.heightAnchor constraintEqualToConstant:58]]];
        all = AZAStack(UILayoutConstraintAxisHorizontal, 8, @[pill, aw]);
    }
    return AZACard(all, 16);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) return [self previewCell];
    BOOL on = ip.section == 1;
    NSString *k = (on ? _on : _off)[ip.row], *info = nil;
    BOOL chats = [self isChats:k], quick = AZAShortcut(k) != nil;
    if (chats) info = T(@"Siempre está", @"Always there");
    else if ([k isEqual:kMenu]) info = on ? T(@"El botón flotante queda escondido", @"The floating button is hidden") : T(@"Al ponerlo se quita el botón flotante", @"Hides the floating button");
    else if (quick) info = T(@"Acceso directo", @"Shortcut");
    else if (!on) info = T(@"Toca para abrirla", @"Tap to open it");
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:chats ? @"lock.circle.fill" : on ? @"minus.circle.fill" : @"plus.circle.fill" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular]] forState:UIControlStateNormal];
    b.tintColor = chats ? UIColor.tertiaryLabelColor : on ? UIColor.systemRedColor : UIColor.systemGreenColor;
    b.enabled = !chats;
    b.accessibilityLabel = [NSString stringWithFormat:on ? T(@"Quitar %@", @"Remove %@") : T(@"Poner %@", @"Add %@"), [self name:k full:YES]];
    b.accessibilityIdentifier = k;
    [b addTarget:self action:@selector(flip:) forControlEvents:UIControlEventTouchUpInside];
    b.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [NSLayoutConstraint activateConstraints:@[[b.widthAnchor constraintEqualToConstant:36], [b.heightAnchor constraintEqualToConstant:44]]];
    NSMutableArray *text = [NSMutableArray arrayWithObject:AZAText([self name:k full:YES], 16, UIFontWeightSemibold, UIColor.labelColor)];
    if (info) [text addObject:AZAText(info, 12, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    UITableViewCell *c = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 10, @[b, [self picture:k size:24 color:on ? [AZATheme accent] : UIColor.secondaryLabelColor],
        AZAStack(UILayoutConstraintAxisVertical, 2, text)]), 6);
    c.showsReorderControl = YES;
    if (!on) c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)t shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip { return NO; }
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section > 0; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section > 0; }

- (void)tell:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)flip:(UIButton *)b {
    NSString *k = b.accessibilityIdentifier;
    if ([_on containsObject:k]) {
        if ([self isChats:k]) return;
        if (_on.count <= kLeast) { [self tell:T(@"Deja al menos dos en la barra.", @"Keep at least two in the bar.")]; return; }
        [_on removeObject:k]; [_off insertObject:k atIndex:0];
    } else {
        if (_on.count >= kMost) { [self tell:T(@"Caben 5. Quita una primero.", @"Only 5 fit. Remove one first.")]; return; }
        [_off removeObject:k]; [_on addObject:k];
    }
    [self save];
    [_table reloadSections:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 3)] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (NSIndexPath *)tableView:(UITableView *)t targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section == 0) to = [NSIndexPath indexPathForRow:0 inSection:1];
    if (to.section == from.section) return to;
    if (from.section == 1) return _on.count <= kLeast || [self isChats:_on[from.row]] ? [NSIndexPath indexPathForRow:_on.count - 1 inSection:1] : to;
    return _on.count >= kMost ? from : to;
}
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableArray *a = from.section == 1 ? _on : _off, *z = to.section == 1 ? _on : _off;
    NSString *k = a[from.row];
    [a removeObjectAtIndex:from.row];
    [z insertObject:k atIndex:MIN((NSUInteger)to.row, z.count)];
    [self save];
    dispatch_async(dispatch_get_main_queue(), ^{ [t reloadData]; });
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2) return;
    NSString *k = _off[ip.row];
    UIViewController *v = [self tab:k];
    UITabBarController *bar = gBar;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{
        if (!v) { AZARun(k); return; }
        AZAReveal(bar, v);
        if (![bar.viewControllers containsObject:v]) return;
        if (!([bar respondsToSelector:@selector(selectTabAsUserAction:)] && [bar selectTabAsUserAction:v])) bar.selectedViewController = v;
    }];
}
@end
