#import "AZATabs.h"
#import "AZACards.h"
#import "AZACallRec.h"
#import "AZANotes.h"
#import "AZAVault.h"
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
static BOOL gQuiet;                              // cambios nuestros: que los ganchos no hagan nada
static void AZARun(NSString *key);

#pragma mark - Accesos directos

static NSArray<NSArray<NSString *> *> *AZAShortcuts(void) {      // llave, nombre en la barra, nombre completo, icono
    return @[@[@"aza.archived", T(@"Archivados", @"Archived"), T(@"Chats archivados", @"Archived chats"), @"archivebox"],
             @[@"aza.notes", T(@"Pendientes", @"To-dos"), T(@"Mis pendientes", @"My to-dos"), @"checklist"],
             @[@"aza.status", T(@"Guardados", @"Saved"), T(@"Estados guardados", @"Saved status"), @"photo.on.rectangle.angled"],
             @[@"aza.calls", T(@"Grabadas", @"Recorded"), T(@"Llamadas grabadas", @"Recorded calls"), @"recordingtape"]];
}
static NSArray<NSString *> *AZAShortcut(NSString *key) {
    for (NSArray *s in AZAShortcuts()) if ([s[0] isEqual:key]) return s;
    return nil;
}
static UIImage *AZASymbolImage(NSString *name) {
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
        gStubs[key] = v;
    }
    return v;
}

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
    for (int pass = 0; pass < 2; pass++)         // si no caben, primero se van los accesos directos
        for (NSInteger i = (NSInteger)out.count - 1; i >= 0 && out.count > kMost; i--) {
            UIViewController *v = out[i];
            if (v != chats && v != guest && v != t.selectedViewController && (pass || [v isKindOfClass:AZATabStub.class])) [out removeObjectAtIndex:i];
        }
    return out.count < kLeast ? nil : out;
}
static NSString *AZANames(NSArray<UIViewController *> *a) {
    NSMutableArray *n = [NSMutableArray array];
    for (UIViewController *v in a) [n addObject:v.tabBarItem.title ?: v.tabBarItem.accessibilityLabel ?: @"?"];
    return [n componentsJoinedByString:@" · "];
}

static void AZAPut(UITabBarController *t, NSArray<UIViewController *> *w) {
    UIViewController *now = t.selectedViewController;
    gQuiet = YES;
    [UIView performWithoutAnimation:^{
        [t setViewControllers:w animated:NO];
        if (t.selectedViewController != now && [w containsObject:now]) t.selectedViewController = now;
    }];
    gQuiet = NO;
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
    if ([key isEqual:@"aza.archived"]) {
        id list = [AZAProvider(t) respondsToSelector:@selector(chatListViewController)] ? [AZAProvider(t) chatListViewController] : nil;
        if (![list respondsToSelector:@selector(showAllArchivedChats)]) return;
        if (t.selectedViewController != chats && !([t respondsToSelector:@selector(selectTabAsUserAction:)] && [t selectTabAsUserAction:chats])) t.selectedViewController = chats;
        [(UINavigationController *)chats popToRootViewControllerAnimated:NO];
        [list showAllArchivedChats];
        return;
    }
    UIViewController *vc = [key isEqual:@"aza.notes"] ? [AZANotesController new] : [key isEqual:@"aza.status"] ? [AZAStatusVaultController new] : [key isEqual:@"aza.calls"] ? [AZACallsController new] : nil;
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
- (UIImageView *)picture:(NSString *)k size:(CGFloat)size color:(UIColor *)color {
    NSArray<NSString *> *s = AZAShortcut(k);
    UITabBarItem *i = [self tab:k].tabBarItem;
    UIImage *img = s ? AZASymbolImage(s[3]) : i.image ?: i.selectedImage ?: AZASymbolImage(@"square");
    UIImageView *v = [[UIImageView alloc] initWithImage:img];     // "Tú" puede traer tu foto: se deja como venga
    v.contentMode = UIViewContentModeScaleAspectFit; v.tintColor = color;
    [NSLayoutConstraint activateConstraints:@[[v.widthAnchor constraintEqualToConstant:size], [v.heightAnchor constraintEqualToConstant:size]]];
    return v;
}

#pragma mark Tabla

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _keys ? 3 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : s == 1 ? _on.count : _off.count; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? UITableViewAutomaticDimension : 8; }
- (CGFloat)tableView:(UITableView *)t estimatedHeightForHeaderInSection:(NSInteger)s { return s ? 64 : 8; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    UIView *h = [UIView new];
    if (!s) return h;
    UIStackView *v = AZAStack(UILayoutConstraintAxisVertical, 2, @[
        AZAText(s == 1 ? T(@"En la barra", @"In the bar") : T(@"Fuera de la barra", @"Not in the bar"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText(s == 1 ? T(@"Arrastra para cambiar el orden. Caben 5.", @"Drag to reorder. Up to 5 fit.")
                       : T(@"Siguen funcionando. Si un aviso necesita una, sale mientras la usas.", @"They keep working. If a notification needs one, it shows while you use it."), 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]);
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [h addSubview:v];
    NSLayoutConstraint *low = [v.bottomAnchor constraintEqualToAnchor:h.bottomAnchor constant:-8];
    low.priority = 999;
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:h.topAnchor constant:20], low,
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
        v.layoutMargins = UIEdgeInsetsMake(8, 2, 7, 2); v.layoutMarginsRelativeArrangement = YES;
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
    if (AZAPrefOn(@"aw_tab")) {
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
    [NSLayoutConstraint activateConstraints:@[[b.widthAnchor constraintEqualToConstant:30], [b.heightAnchor constraintEqualToConstant:44]]];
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
