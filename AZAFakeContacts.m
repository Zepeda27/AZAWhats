#import "AZAFakeContacts.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZATheme.h"
#import "AZALog.h"
#import "AZAFocus.h"

// =====================================================================
// AZAWhats — Contacto falso (aza_fake)
// Mantén presionada la FOTO de un contacto en la lista -> menú para ponerle un
// nombre falso que SOLO ves tú (ej. "Mami" -> "Juan Querendón"). La foto queda
// con las INICIALES (JQ) por defecto. Es solo visual en tu teléfono; WhatsApp
// manda por número, no por nombre, así que la otra persona no se entera.
//
// Se identifica el contacto por su JID (estable). El nombre falso se aplica en:
//  - la lista de chats  (WAMutableChatSession displayName / displayNameOrDefault / contactName)
//  - la info del contacto (WAContact compositeName / shortName / loadedFullName)
//  - la celda directa (nameLabel + foto de iniciales), por si algo va en caché.
// Guardado: aza_fake = { "<jid>": { fake:"...", real:"..." } }
// =====================================================================

// Selectores presentes en WAContact y WAMutableChatSession (evita performSelector con ARC).
@interface NSObject (AZAFakeSel)
- (id)chatJID;
- (NSString *)stringRepresentation;
@end

static NSUserDefaults *FD(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *const kFake = @"aza_fake";
static NSString *FT(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

static NSDictionary *FMap(void) { return [FD() dictionaryForKey:kFake] ?: @{}; }
static void FSave(NSDictionary *m) { [FD() setObject:m forKey:kFake]; [FD() synchronize]; }

static NSString *JIDStr(id jid) {
    if (!jid) return nil;
    @try {
        if ([jid respondsToSelector:@selector(stringRepresentation)]) {
            NSString *s = [jid stringRepresentation];
            if (s.length) return s;
        }
        NSString *d = [jid description];
        return d.length ? d : nil;
    } @catch (__unused NSException *e) { return nil; }
}
static NSString *FakeFor(NSString *jid) {
    if (!jid.length) return nil;
    id e = FMap()[jid];
    if ([e isKindOfClass:NSDictionary.class]) { NSString *f = e[@"fake"]; return f.length ? f : nil; }
    return nil;
}
static NSString *RealFor(NSString *jid) {
    id e = FMap()[jid];
    if ([e isKindOfClass:NSDictionary.class]) return e[@"real"];
    return nil;
}

#pragma mark - Imagen de iniciales

static NSString *Initials(NSString *name) {
    NSMutableString *out = [NSMutableString string];
    for (NSString *w in [name componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (!w.length) continue;
        [out appendString:[[w substringToIndex:1] uppercaseString]];
        if (out.length >= 2) break;
    }
    if (!out.length && name.length) [out appendString:[[name substringToIndex:1] uppercaseString]];
    return out.length ? out : @"?";
}
static UIColor *ColorFor(NSString *name) {
    unsigned long h = 5381; for (NSUInteger i = 0; i < name.length; i++) h = ((h << 5) + h) + [name characterAtIndex:i];
    CGFloat hue = (h % 360) / 360.0;
    return [UIColor colorWithHue:hue saturation:0.55 brightness:0.80 alpha:1.0];
}
static UIImage *InitialsImage(NSString *name, CGSize size) {
    static NSCache *cache; static dispatch_once_t once; dispatch_once(&once, ^{ cache = [NSCache new]; });
    CGFloat side = MAX(size.width, 40); if (side > 300) side = 300;
    NSString *key = [NSString stringWithFormat:@"%@|%d", name, (int)side];
    UIImage *cached = [cache objectForKey:key]; if (cached) return cached;
    CGSize sz = CGSizeMake(side, side);
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:sz] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [ColorFor(name) setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, side, side)] fill];
        NSString *ini = Initials(name);
        UIFont *f = [UIFont systemFontOfSize:side * 0.40 weight:UIFontWeightSemibold];
        NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: UIColor.whiteColor };
        CGSize ts = [ini sizeWithAttributes:at];
        [ini drawAtPoint:CGPointMake((side - ts.width) / 2, (side - ts.height) / 2) withAttributes:at];
    }];
    [cache setObject:img forKey:key];
    return img;
}

#pragma mark - Ganchos de nombre (por chatJID)

// Trampolín genérico: llama al original y, si [self chatJID] está en el mapa, devuelve el falso.
#define NTR(VAR) \
    static NSString *(*VAR)(id, SEL); \
    static NSString *t_##VAR(id s, SEL c) { \
        NSString *r = VAR(s, c); \
        @try { NSString *f = FakeFor(JIDStr([s chatJID])); if (f) return f; } \
        @catch (__unused NSException *e) {} \
        return r; \
    }
NTR(cs_display) NTR(cs_displayDef) NTR(cs_contactName)
NTR(ct_composite) NTR(ct_short) NTR(ct_full)

static void HookStr(const char *cls, const char *sel, IMP to, void **old) {
    Class c = objc_getClass(cls); if (!c) return;
    SEL s = sel_registerName(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", "@16@0:8")) return;
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, to, "@16@0:8")) method_setImplementation(m, to);
}

#pragma mark - Long-press en la foto -> menú

static UIViewController *TopVC(void) {
    UIWindow *key = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { key = w; break; }
        if (key) break;
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

@interface AZAFakeLP : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)onLP:(UILongPressGestureRecognizer *)g;
@end

@implementation AZAFakeLP
+ (instancetype)shared { static AZAFakeLP *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [AZAFakeLP new]; }); return s; }
// Permite que mi gesto conviva con el long-press propio de WhatsApp en la celda.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return YES; }
- (id)cellFrom:(UIView *)v {
    Class cc = objc_getClass("WAChatSessionCell");
    id x = v;
    while (x && ![x isKindOfClass:cc]) x = [x superview];
    return x;
}
- (void)onLP:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    id cell = [self cellFrom:g.view]; if (!cell) return;
    id cs = nil; @try { cs = [cell valueForKey:@"chatSession"]; } @catch (__unused NSException *e) {}
    NSString *jid = JIDStr([cs respondsToSelector:@selector(chatJID)] ? [cs chatJID] : nil);
    if (!jid.length) return;
    NSString *fake = FakeFor(jid);
    NSString *real = RealFor(jid);
    if (!real.length) { @try { real = [cs valueForKey:@"displayName"]; } @catch (__unused NSException *e) {} }
    [self menuForJID:jid real:real fake:fake cell:cell];
}
- (void)menuForJID:(NSString *)jid real:(NSString *)real fake:(NSString *)fake cell:(id)cell {
    UIViewController *top = TopVC(); if (!top) return;
    NSString *who = real.length ? real : FT(@"este contacto", @"this contact");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:FT(@"Contacto falso", @"Fake contact")
                                                              message:[NSString stringWithFormat:FT(@"Contacto: %@", @"Contact: %@"), who]
                                                       preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:(fake.length ? FT(@"Cambiar nombre falso", @"Change fake name") : FT(@"Ponerle nombre falso", @"Set fake name"))
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self promptForJID:jid real:real current:fake cell:cell];
    }]];
    if (fake.length) {
        [a addAction:[UIAlertAction actionWithTitle:FT(@"Quitar nombre falso", @"Remove fake name") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            NSMutableDictionary *m = [FMap() mutableCopy]; [m removeObjectForKey:jid]; FSave(m);
            @try { [cell setNeedsLayout]; } @catch (__unused NSException *e) {}
        }]];
    }
    BOOL allowed = AZAFocusAllowed(jid);
    NSString *shown = fake.length ? fake : real;
    [a addAction:[UIAlertAction actionWithTitle:(allowed ? FT(@"Quitar de concentración", @"Remove from focus") : FT(@"Permitir en concentración", @"Allow in focus mode"))
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        AZAFocusSetAllowed(jid, shown, !allowed);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    if (a.popoverPresentationController) { a.popoverPresentationController.sourceView = cell; a.popoverPresentationController.sourceRect = [cell bounds]; }
    [top presentViewController:a animated:YES completion:nil];
}
- (void)promptForJID:(NSString *)jid real:(NSString *)real current:(NSString *)current cell:(id)cell {
    UIViewController *top = TopVC(); if (!top) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:FT(@"Nombre falso", @"Fake name")
                                                              message:FT(@"Solo lo ves tú, en tu teléfono. La foto quedará con las iniciales.", @"Only you see it, on your phone. The photo will use the initials.")
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = FT(@"Ej. Juan Querendón", @"e.g. Juan Querendon"); tf.text = current ?: @""; tf.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Guardar", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *f = [(wa.textFields.firstObject.text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSMutableDictionary *m = [FMap() mutableCopy];
        if (f.length) m[jid] = @{ @"fake": f, @"real": (real.length ? real : @"") };
        else [m removeObjectForKey:jid];
        FSave(m);
        @try {
            UILabel *nl = [cell valueForKey:@"nameLabel"];
            UIImageView *pic = [cell valueForKey:@"imageViewContactPicture"];
            if (f.length) {
                if ([nl isKindOfClass:UILabel.class]) nl.text = f;
                if ([pic isKindOfClass:UIImageView.class]) pic.image = InitialsImage(f, pic.bounds.size);
            }
            [cell setNeedsLayout];
        } @catch (__unused NSException *e) {}
    }]];
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - Gancho de la celda (aplicar nombre/foto + pegar el long-press)

static char kLP;
static void AttachLP(UIView *pic) {
    if (!pic || objc_getAssociatedObject(pic, &kLP)) return;
    objc_setAssociatedObject(pic, &kLP, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    pic.userInteractionEnabled = YES;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:[AZAFakeLP shared] action:@selector(onLP:)];
    g.minimumPressDuration = 0.4;
    g.delegate = [AZAFakeLP shared];
    [pic addGestureRecognizer:g];
}

// Cache de chats (jid -> nombre real), recogido de la lista que WhatsApp ya muestra.
// Sirve para elegir el contacto en la pantalla de Contacto falso, sin tocar la base de datos.
static NSMutableArray<NSString *> *gChatOrder;
static NSMutableDictionary<NSString *, NSString *> *gChatName;
static void RememberChat(NSString *jid, NSString *name) {
    if (!jid.length || !name.length) return;
    static dispatch_once_t once; dispatch_once(&once, ^{ gChatOrder = [NSMutableArray array]; gChatName = [NSMutableDictionary dictionary]; });
    gChatName[jid] = name;
    [gChatOrder removeObject:jid];
    [gChatOrder insertObject:jid atIndex:0];
    while (gChatOrder.count > 300) { NSString *last = gChatOrder.lastObject; [gChatOrder removeLastObject]; [gChatName removeObjectForKey:last]; }
}

// --- Gancho del proveedor de miniaturas de WhatsApp ---
// WDSProfilePhotoView es opaco (no se le mete la imagen). El punto correcto es la miniatura.
//  - Contacto falso: devuelve iniciales del nombre falso (lo arregla en toda la app).
//  - Sin foto (toggle initials_nopic): devuelve iniciales del nombre real en vez del gris.
static NSString *JIDFromIDP(id idp) {
    @try { if ([idp respondsToSelector:@selector(chatJID)]) return JIDStr([idp chatJID]); } @catch (__unused NSException *e) {}
    return nil;
}
static NSString *NameFromIDP(id idp, NSString *jid) {
    for (NSString *name in @[@"compositeName", @"displayName", @"fullName", @"chatTitle", @"contactName", @"name", @"title", @"pushName", @"shortName"]) {
        SEL s = NSSelectorFromString(name);
        if ([idp respondsToSelector:s]) {
            @try { id v = ((id (*)(id, SEL))objc_msgSend)(idp, s); if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v; }
            @catch (__unused NSException *e) {}
        }
    }
    return jid ? gChatName[jid] : nil;
}
// Decide qué imagen mostrar: iniciales del falso, o iniciales de color si no hay foto.
static UIImage *AZAAvatarSub(id mgr, id idp, id chatJID, UIImage *orig) {
    @try {
        NSString *jid = chatJID ? JIDStr(chatJID) : JIDFromIDP(idp);
        NSString *fake = FakeFor(jid);
        if (fake.length) { UIImage *im = InitialsImage(fake, CGSizeMake(100, 100)); if (im) return im; }
        if (![FD() boolForKey:@"initials_nopic"]) return orig;
        // ¿sin foto con certeza?
        BOOL absent = NO;
        SEL a = @selector(syncIsProfilePictureKnownAbsentForIdentifierProviding:);
        if (idp && [mgr respondsToSelector:a]) absent = ((BOOL (*)(id, SEL, id))objc_msgSend)(mgr, a, idp);
        if (!absent) return orig;
        NSString *name = NameFromIDP(idp, jid);
        if (name.length) { UIImage *im = InitialsImage(name, CGSizeMake(100, 100)); if (im) return im; }
    } @catch (__unused NSException *e) {}
    return orig;
}
// Rutas sync por las que la lista/encabezado pueden pedir el avatar (enganchamos varias).
static UIImage *(*o_thumb4)(id, SEL, id, id, long long, BOOL);
static UIImage *h_thumb4(id self, SEL _cmd, id idp, id chatJID, long long sat, BOOL dark) {
    return AZAAvatarSub(self, idp, chatJID, o_thumb4(self, _cmd, idp, chatJID, sat, dark));
}
static UIImage *(*o_thumb1)(id, SEL, id);
static UIImage *h_thumb1(id self, SEL _cmd, id idp) {
    return AZAAvatarSub(self, idp, nil, o_thumb1(self, _cmd, idp));
}
static UIImage *(*o_thumbTmp)(id, SEL, id, BOOL);
static UIImage *h_thumbTmp(id self, SEL _cmd, id idp, BOOL tmp) {
    return AZAAvatarSub(self, idp, nil, o_thumbTmp(self, _cmd, idp, tmp));
}
static UIImage *(*o_best)(id, SEL, id, BOOL);
static UIImage *h_best(id self, SEL _cmd, id idp, BOOL full) {
    return AZAAvatarSub(self, idp, nil, o_best(self, _cmd, idp, full));
}

static void (*cell_layout)(id, SEL);
static void t_cell_layout(id self, SEL _cmd) {
    cell_layout(self, _cmd);
    @try {
        UIImageView *pic = [self valueForKey:@"imageViewContactPicture"];
        AttachLP(pic);
        id cs = [self valueForKey:@"chatSession"];
        NSString *jid = JIDStr([cs respondsToSelector:@selector(chatJID)] ? [cs chatJID] : nil);
        NSString *fake = FakeFor(jid);
        // Recordar el chat para el selector (nombre real: el guardado si ya es falso, si no el que muestra).
        NSString *realName = fake ? RealFor(jid) : nil;
        if (!realName.length) { @try { realName = [cs valueForKey:@"displayName"]; } @catch (__unused NSException *e) {} }
        RememberChat(jid, realName);
        if (fake) {
            UILabel *nl = [self valueForKey:@"nameLabel"];
            if ([nl isKindOfClass:UILabel.class] && ![nl.text isEqualToString:fake]) nl.text = fake;
            if ([pic isKindOfClass:UIImageView.class]) {
                UIImage *ini = InitialsImage(fake, pic.bounds.size);
                if (pic.image != ini) pic.image = ini;
            }
        }
    } @catch (__unused NSException *e) {}
}

__attribute__((constructor)) static void AZAFakeLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    [FD() registerDefaults:@{ @"initials_nopic": @YES }];
    HookStr("WAMutableChatSession", "displayName",          (IMP)t_cs_display,     (void **)&cs_display);
    HookStr("WAMutableChatSession", "displayNameOrDefault", (IMP)t_cs_displayDef,  (void **)&cs_displayDef);
    HookStr("WAMutableChatSession", "contactName",          (IMP)t_cs_contactName, (void **)&cs_contactName);
    HookStr("WAContact", "compositeName",   (IMP)t_ct_composite, (void **)&ct_composite);
    HookStr("WAContact", "shortName",       (IMP)t_ct_short,     (void **)&ct_short);
    HookStr("WAContact", "loadedFullName",  (IMP)t_ct_full,      (void **)&ct_full);
    Class cell = objc_getClass("WAChatSessionCell");
    Method m = cell ? class_getInstanceMethod(cell, @selector(layoutSubviews)) : NULL;
    if (m) { cell_layout = (void (*)(id, SEL))method_getImplementation(m); method_setImplementation(m, (IMP)t_cell_layout); }
    // Gancho de miniaturas (foto del contacto falso + iniciales de los sin foto).
    // Enganchamos varias rutas sync porque la lista puede usar cualquiera.
    Class pm = objc_getClass("WAProfilePictureManager");
    if (pm) {
        void (^hook)(SEL, IMP, void **) = ^(SEL s, IMP h, void **save) {
            Method m = class_getInstanceMethod(pm, s);
            if (m) { *save = (void *)method_getImplementation(m); method_setImplementation(m, h); }
        };
        hook(@selector(cachedProfilePictureThumbnailForIdentifierProviding:chatJID:saturationLevel:useDarkModePlaceholderColors:), (IMP)h_thumb4, (void **)&o_thumb4);
        hook(@selector(cachedProfilePictureThumbnailForIdentifierProviding:), (IMP)h_thumb1, (void **)&o_thumb1);
        hook(@selector(profilePictureThumbnailForIdentifierProviding:temporary:), (IMP)h_thumbTmp, (void **)&o_thumbTmp);
        hook(@selector(bestAvailablePictureForIdentifierProviding:isFullSized:), (IMP)h_best, (void **)&o_best);
    }
    AZALog(@"🎭 contacto falso: listo (%lu alias)", (unsigned long)FMap().count);
}

#pragma mark - Selector de contacto (+)

@interface AZAContactPickVC : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) void (^onPick)(NSString *jid, NSString *name);
@end
@implementation AZAContactPickVC {
    NSArray<NSString *> *_all;
    NSArray<NSString *> *_shown;
    UISearchController *_sc;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = FT(@"Elegir contacto", @"Choose contact");
    [AZATheme styleTable:self.tableView];
    _all = gChatOrder ? [gChatOrder copy] : @[];
    _shown = _all;
    _sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    _sc.searchResultsUpdater = self;
    _sc.obscuresBackgroundDuringPresentation = NO;
    _sc.searchBar.placeholder = FT(@"Buscar", @"Search");
    self.navigationItem.searchController = _sc;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    NSString *q = [sc.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!q.length) { _shown = _all; [self.tableView reloadData]; return; }
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *jid in _all) { NSString *n = gChatName[jid]; if (n && [n rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound) [r addObject:jid]; }
    _shown = r; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)_shown.count); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return _all.count ? nil : FT(@"Abre tu lista de chats una vez y vuelve aquí para que aparezcan.", @"Open your chat list once and come back so they appear here.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor;
    if (_shown.count == 0) {
        c.textLabel.text = _all.count ? FT(@"Sin resultados", @"No results") : FT(@"Sin chats todavía", @"No chats yet");
        c.textLabel.textColor = UIColor.secondaryLabelColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSString *jid = _shown[ip.row];
    c.textLabel.text = gChatName[jid];
    if (FakeFor(jid)) c.detailTextLabel.text = nil;   // ya tiene falso; se puede re-elegir
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row >= (NSInteger)_shown.count) return;
    NSString *jid = _shown[ip.row]; NSString *n = gChatName[jid];
    void (^cb)(NSString *, NSString *) = self.onPick;
    [self.navigationController popViewControllerAnimated:YES];
    if (cb) cb(jid, n);
}
@end

#pragma mark - Pantalla de ajustes (lista + ayuda)

@implementation AZAFakeContactsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = FT(@"Contacto falso", @"Fake contact");
    [AZATheme styleTable:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addTapped)];
}
- (void)addTapped {
    AZAContactPickVC *vc = [AZAContactPickVC new];
    __weak typeof(self) ws = self;
    vc.onPick = ^(NSString *jid, NSString *name) { [ws promptFakeForJID:jid real:name]; };
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)promptFakeForJID:(NSString *)jid real:(NSString *)real {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:FT(@"Nombre falso", @"Fake name")
        message:[NSString stringWithFormat:FT(@"%@ → el nombre que solo verás tú. La foto quedará con las iniciales.", @"%@ → a name only you will see. The photo uses the initials."), real.length ? real : FT(@"Contacto", @"Contact")]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = FT(@"Ej. Juan Querendón", @"e.g. Juan Querendon"); tf.text = FakeFor(jid) ?: @""; tf.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    __weak UIAlertController *wa = a; __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Guardar", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *f = [(wa.textFields.firstObject.text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSMutableDictionary *m = [FMap() mutableCopy];
        if (f.length) m[jid] = @{ @"fake": f, @"real": (real.length ? real : @"") };
        else [m removeObjectForKey:jid];
        FSave(m); [ws.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSArray *)keys { return [FMap().allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) {
    return [(RealFor(x) ?: x) localizedCaseInsensitiveCompare:(RealFor(y) ?: y)]; }]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return FT(@"Toca + para elegir un contacto y ponerle un nombre falso. La foto queda con las iniciales. Solo lo ves tú; la otra persona no se entera.",
              @"Tap + to choose a contact and set a fake name. The photo uses the initials. Only you see it.");
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)[self keys].count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *k = [self keys];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (k.count == 0) {
        c.textLabel.text = FT(@"Sin contactos falsos", @"No fake contacts");
        c.detailTextLabel.text = FT(@"Toca + para elegir un contacto", @"Tap + to choose a contact");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.imageView.image = nil;
        return c;
    }
    NSString *jid = k[ip.row];
    NSString *fake = FakeFor(jid) ?: @"";
    NSString *real = RealFor(jid) ?: @"";
    c.textLabel.text = fake;
    c.detailTextLabel.text = real.length ? [FT(@"Real: ", @"Real: ") stringByAppendingString:real] : @"";
    c.imageView.image = InitialsImage(fake, CGSizeMake(40, 40));
    c.imageView.layer.cornerRadius = 20; c.imageView.clipsToBounds = YES;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *k = [self keys]; if (ip.row >= (NSInteger)k.count) return;
    [self promptFakeForJID:k[ip.row] real:RealFor(k[ip.row])];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return [self keys].count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    NSArray *k = [self keys]; if (ip.row >= (NSInteger)k.count) return;
    NSMutableDictionary *m = [FMap() mutableCopy]; [m removeObjectForKey:k[ip.row]]; FSave(m);
    [self.tableView reloadData];
}
@end
