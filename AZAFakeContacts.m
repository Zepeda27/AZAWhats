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

// NOTA: cachedProfilePictureThumbnailForIdentifierProviding: NO devuelve un UIImage, sino un
// envoltorio (WAProfilePictureCacheItem) que WhatsApp consulta con -isLoaded; devolver un UIImage
// ahi cierra la app. La via SEGURA es enganchar -placeholderImage de ese envoltorio (y sus
// hermanos): ese metodo SI devuelve un UIImage. Ahi ponemos las iniciales de color cuando el
// contacto no tiene foto (WhatsApp muestra el placeholder justo cuando no hay foto que cargar).

// Nombre para las iniciales: falso si lo hay; si no, el del cache de chats; si no, del identificador.
// Instancia de WANameDirectory, capturada la primera vez que WhatsApp la usa (hook abajo).
static id gNameDir = nil;

// El JID del item: identifier ES el JID (WAUserOrGroupOrNewsletterJID); chatJID a veces viene nil.
static id AZAItemJID(id item) {
    @try { if ([item respondsToSelector:@selector(identifier)]) { id v = [item valueForKey:@"identifier"]; if (v) return v; } } @catch (__unused NSException *e) {}
    @try { if ([item respondsToSelector:@selector(chatJID)]) return [item valueForKey:@"chatJID"]; } @catch (__unused NSException *e) {}
    return nil;
}

// Resuelve JID -> nombre con WANameDirectory (puede devolver NSString o un WAName).
static NSString *AZANameFromDir(id jidObj) {
    if (!gNameDir || !jidObj) return nil;
    @try {
        id (*msg)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
        id nm = msg(gNameDir, sel_registerName("nameForJID:"), jidObj);
        if ([nm isKindOfClass:NSString.class]) return [(NSString *)nm length] ? nm : nil;
        for (NSString *s in @[@"fullName", @"compositeName", @"displayName", @"name"]) {
            if ([nm respondsToSelector:NSSelectorFromString(s)]) {
                id v = [nm valueForKey:s];
                if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSString *AZANameForPic(id item, NSString *jid) {
    id jidObj = AZAItemJID(item);
    NSString *j = jid.length ? jid : JIDStr(jidObj);
    NSString *f = j.length ? FakeFor(j) : nil; if (f.length) return f;
    NSString *dir = AZANameFromDir(jidObj); if (dir.length) return dir;   // lo más confiable
    if (j.length && gChatName) { NSString *n = gChatName[j]; if (n.length) return n; }
    return nil;
}

// Captura la instancia de WANameDirectory al vuelo (WhatsApp la usa para los nombres de la lista).
static id (*namedir_orig)(id, SEL, id);
static id t_namedir(id self, SEL c, id jid) {
    if (!gNameDir) gNameDir = self;
    return namedir_orig(self, c, jid);
}

// Cuerpo comun: si el toggle esta activo y hay nombre, devuelve las iniciales de color del tamano
// que tendria el placeholder original; si no, deja el placeholder tal cual.
static UIImage *AZAPlaceholder(id self, UIImage *orig) {
    @try {
        if (![FD() boolForKey:@"initials_nopic"]) return orig;
        id jidObj = [self respondsToSelector:@selector(chatJID)] ? [self valueForKey:@"chatJID"] : nil;
        NSString *jid = JIDStr(jidObj);
        NSString *name = AZANameForPic(self, jid);
        if (name.length) {
            CGSize sz = (orig && orig.size.width > 1) ? orig.size : CGSizeMake(100, 100);
            UIImage *ini = InitialsImage(name, sz);
            if (ini) return ini;
        }
    } @catch (__unused NSException *e) {}
    return orig;
}
static UIImage *(*ph_cache)(id, SEL);
static UIImage *t_ph_cache(id s, SEL c) { return AZAPlaceholder(s, ph_cache(s, c)); }
static UIImage *(*ph_orph)(id, SEL);
static UIImage *t_ph_orph(id s, SEL c) { return AZAPlaceholder(s, ph_orph(s, c)); }
static UIImage *(*ph_full)(id, SEL);
static UIImage *t_ph_full(id s, SEL c) { return AZAPlaceholder(s, ph_full(s, c)); }
static UIImage *(*ph_thumb)(id, SEL);
static UIImage *t_ph_thumb(id s, SEL c) { return AZAPlaceholder(s, ph_thumb(s, c)); }

// --- Marcar la silueta de WhatsApp cuando se genera ---
// La lista de chats NO lee -placeholderImage; muestra la imagen que produce
// WAContactPlaceholderImageLoader (la silueta tintada). No trae el nombre, así que
// solo la MARCAMOS; en la celda (que sí tiene el chat) detectamos la marca y pintamos iniciales.
static char kAZAPlaceholderMark;
static UIImage *AZAMark(UIImage *img) {
    if ([img isKindOfClass:UIImage.class])
        objc_setAssociatedObject(img, &kAZAPlaceholderMark, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return img;
}
// Enganche de método de CLASE (+): el método vive en la metaclase.
static void HookCls(const char *cls, const char *sel, const char *types, IMP to, void **old) {
    Class c = objc_getClass(cls); if (!c) return;
    Class meta = object_getClass(c);
    SEL s = sel_registerName(sel);
    Method m = class_getInstanceMethod(meta, s);
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) return;
    *old = (void *)method_getImplementation(m);
    method_setImplementation(m, to);
}
static UIImage *(*pl_personal)(Class, SEL, id, long);       // ...WithColor:userInterfaceStyle:
static UIImage *t_pl_personal(Class s, SEL c, id col, long st) { return AZAMark(pl_personal(s, c, col, st)); }
static UIImage *(*pl_personalV2)(Class, SEL, id, id);       // V2...WithFillColor:backgroundColor:
static UIImage *t_pl_personalV2(Class s, SEL c, id a, id b) { return AZAMark(pl_personalV2(s, c, a, b)); }
static UIImage *(*pl_groupV2)(Class, SEL, id, id);
static UIImage *t_pl_groupV2(Class s, SEL c, id a, id b) { return AZAMark(pl_groupV2(s, c, a, b)); }

// --- EL punto bueno: el propio item dibuja su silueta aquí, y trae el chatJID. ---
// Enganche de método de instancia con firma a medida (HookStr solo acepta @16@0:8).
static void HookT(const char *cls, const char *sel, const char *types, IMP to, void **old) {
    Class c = objc_getClass(cls); if (!c) return;
    SEL s = sel_registerName(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) return;
    *old = (void *)method_getImplementation(m);
    method_setImplementation(m, to);
}
// -getPlaceholderImageWithColor: (@20@0:8B16) → devuelve la silueta. La cambiamos por iniciales.
static UIImage *AZAPlaceholderItem(id self, UIImage *orig) {
    @try {
        if (![FD() boolForKey:@"initials_nopic"]) return orig;
        NSString *name = AZANameForPic(self, nil);   // saca el JID del identifier y resuelve el nombre
        static int dn = 0;
        if (dn < 8) { dn++; AZALog(@"🔬 ph dir=%d name=%@", gNameDir != nil, name ?: @"(NIL)"); }
        if (name.length) {
            CGSize sz = (orig && orig.size.width > 1) ? orig.size : CGSizeMake(100, 100);
            UIImage *ini = InitialsImage(name, sz);
            if (ini) return ini;
        }
    } @catch (__unused NSException *e) {}
    return orig;
}
static UIImage *(*gph_thumb)(id, SEL, BOOL);
static UIImage *t_gph_thumb(id s, SEL c, BOOL b) { return AZAPlaceholderItem(s, gph_thumb(s, c, b)); }
static UIImage *(*gph_full)(id, SEL, BOOL);
static UIImage *t_gph_full(id s, SEL c, BOOL b) { return AZAPlaceholderItem(s, gph_full(s, c, b)); }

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
        } else if ([pic isKindOfClass:UIImageView.class]) {
            UIImage *cur = pic.image;
            static int dn = 0;
            if (dn < 16) {
                dn++;
                AZALog(@"🔬 avatar name=%@ img=%@ tam=%@ modo=%ld marcada=%d tint=%@ renderOrig=%@",
                       realName.length ? realName : @"(nil)",
                       cur ? @"sí" : @"NIL",
                       cur ? NSStringFromCGSize(cur.size) : @"-",
                       cur ? (long)cur.renderingMode : -1L,
                       (cur && objc_getAssociatedObject(cur, &kAZAPlaceholderMark)) ? 1 : 0,
                       pic.tintColor ? @"sí" : @"no",
                       cur ? (cur.imageAsset ? @"asset" : @"plano") : @"-");
            }
            // Intento: si está marcada como silueta, pintar iniciales.
            if ([FD() boolForKey:@"initials_nopic"] && realName.length && cur &&
                objc_getAssociatedObject(cur, &kAZAPlaceholderMark)) {
                UIImage *ini = InitialsImage(realName, pic.bounds.size);
                if (ini && pic.image != ini) pic.image = ini;
            }
        }
    } @catch (__unused NSException *e) {}
}

// --- Diagnóstico del WIDGET: app group propio vs el de WhatsApp, y si el appex está ---
extern NSString *AZANotifGroupId(void);  // definido en AZANotifSound.m (lee el entitlement)
static void AZAWidgetDiag(void) {
    @try {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *mine = AZANotifGroupId();
        NSURL *mineC = mine ? [fm containerURLForSecurityApplicationGroupIdentifier:mine] : nil;
        NSURL *waC = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.net.whatsapp.WhatsApp.shared"];
        NSString *plug = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"PlugIns/WidgetExtension.appex"];
        BOOL hasWidget = [fm fileExistsAtPath:plug];
        AZALog(@"🧩WIDGET grupo_mio=%@ contenedor_mio=%@ grupo_wa=%@ appex=%d",
               mine ?: @"(nil)", mineC ? @"sí" : @"NO",
               waC ? @"accesible" : @"no(esperado)", hasWidget);
    } @catch (__unused NSException *e) {}
}

__attribute__((constructor)) static void AZAFakeLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    AZAWidgetDiag();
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
    // Iniciales de color para contactos sin foto: enganchamos -placeholderImage (devuelve UIImage,
    // via segura). Cubrimos las 4 clases de la familia para que salga en lista, chat y perfil.
    HookStr("WAProfilePictureCacheItem",          "placeholderImage", (IMP)t_ph_cache, (void **)&ph_cache);
    HookStr("WAProfilePictureOrPlaceholderItem",  "placeholderImage", (IMP)t_ph_orph,  (void **)&ph_orph);
    HookStr("WAProfilePictureFullSizedCacheItem", "placeholderImage", (IMP)t_ph_full,  (void **)&ph_full);
    HookStr("WAProfilePictureThumbnailCacheItem", "placeholderImage", (IMP)t_ph_thumb, (void **)&ph_thumb);
    // Marcar la silueta tintada que genera WhatsApp (la lista la usa en vez de -placeholderImage).
    HookCls("WAContactPlaceholderImageLoader", "personalPicturePlaceholderThumbnailSizedWithColor:userInterfaceStyle:", "@32@0:8@16q24", (IMP)t_pl_personal,   (void **)&pl_personal);
    HookCls("WAContactPlaceholderImageLoader", "personalPicturePlaceholderV2ThumbnailSizedWithFillColor:backgroundColor:", "@32@0:8@16@24", (IMP)t_pl_personalV2, (void **)&pl_personalV2);
    HookCls("WAContactPlaceholderImageLoader", "groupPicturePlaceholderV2ThumbnailSizedWithFillColor:backgroundColor:",    "@32@0:8@16@24", (IMP)t_pl_groupV2,    (void **)&pl_groupV2);
    // EL bueno: el item dibuja su silueta en getPlaceholderImageWithColor: (tiene chatJID) → iniciales.
    HookT("WAProfilePictureThumbnailCacheItem", "getPlaceholderImageWithColor:", "@20@0:8B16", (IMP)t_gph_thumb, (void **)&gph_thumb);
    HookT("WAProfilePictureFullSizedCacheItem", "getPlaceholderImageWithColor:", "@20@0:8B16", (IMP)t_gph_full,  (void **)&gph_full);
    // Capturar WANameDirectory para resolver JID -> nombre dentro del hook de arriba.
    HookT("WANameDirectory", "nameForJID:", "@24@0:8@16", (IMP)t_namedir, (void **)&namedir_orig);
    AZALog(@"🔬 reg: gph_thumb=%d gph_full=%d ph_cache=%d ph_thumb=%d pl_personal=%d pl_pV2=%d",
           gph_thumb != NULL, gph_full != NULL, ph_cache != NULL, ph_thumb != NULL, pl_personal != NULL, pl_personalV2 != NULL);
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
