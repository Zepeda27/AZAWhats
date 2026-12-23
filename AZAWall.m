#import "AZAWall.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAChats.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — El tema en todas partes (theme_all)
// El tema que se elige en WhatsApp (Ajustes › Chats › Tema) solo se ve dentro de los chats. Aquí
// se lee ese mismo tema y se pinta detrás de las listas: Chats, Novedades, Llamadas, Contactos y Tú.
// Es pintura nuestra: los "temas de la app" de WhatsApp son de su suscripción de pago y no se tocan.
//   Datos:  userContext.wallpaperLibrary (WAWallpaperLibrary): imagen, color y colorScheme
//   Lugar:  tableView.backgroundView de cada pantalla; las filas se ponen a tono al ir a mostrarse
// Con imagen, las filas quedan transparentes y va un velo encima para que se lea (aza_wall_veil).
// Con color liso, las filas llevan ese mismo color: así al deslizar un chat no se transparenta nada.
// (clases revisadas en WhatsApp 26.49.75)
// =====================================================================

@interface NSObject (AZAWall)
- (id)wallpaperLibrary;
- (id)colorScheme;
- (UIImage *)wallpaperImageLight;
- (UIImage *)wallpaperImageDark;
- (UIColor *)chatBackgroundColorLight;
- (UIColor *)chatBackgroundColorDark;
- (UIColor *)chatBackgroundWallpaper;
- (UIColor *)chatForegroundWallpaper;
- (UIColor *)accent;
- (UITableView *)tableView;
@end
#define OK(o, s) [(id)(o) respondsToSelector:@selector(s)]

static NSArray<NSString *> *AZAScreens(void) {
    return @[@"WAChatListViewController", @"WAUpdatesTabViewController", @"WACallHistoryViewController", @"WASettingsViewController", @"_TtC13WAContactsHub25ContactsTabViewController"];
}

#pragma mark - Seguro contra cierres

static NSString *const kBoot = @"aza_wall_boot";
static void AZABootOK(void) { NSUserDefaults *d = NSUserDefaults.standardUserDefaults; if ([d integerForKey:kBoot]) [d setInteger:0 forKey:kBoot]; }
static void AZABootMark(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:[d integerForKey:kBoot] + 1 forKey:kBoot];
    [d synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZABootOK(); });
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { AZABootOK(); }];
}

#pragma mark - El tema elegido

@interface AZAWallLook : NSObject
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIColor *back, *ink;                 // fondo; color de los dibujitos si la imagen es una plantilla
@end
@implementation AZAWallLook @end

static AZAWallLook *gLook[2];                                      // 0 claro, 1 oscuro
static UIColor *gTint;
static NSString *const kTint = @"aza_wall_tint";                    // el último, para que al abrir ya salga con ese color
UIColor *AZAWallAccent(void) {
    if (!AZAPrefOn(@"theme_all")) return nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *c = [NSUserDefaults.standardUserDefaults arrayForKey:kTint];
        if (c.count == 3 && !gTint) gTint = [UIColor colorWithRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:1];
    });
    return gTint;
}
extern void AZAAccentAgain(void);                                  // AZAColors.xm

static UIColor *AZAFlat(id c, UITraitCollection *t) {               // sin alfa ni variantes
    if (![c isKindOfClass:UIColor.class]) return nil;
    CGFloat r, g, b, a;
    UIColor *x = [c resolvedColorWithTraitCollection:t];
    return [x getRed:&r green:&g blue:&b alpha:&a] && a > 0.5 ? [UIColor colorWithRed:r green:g blue:b alpha:1] : nil;
}
static BOOL AZARead(void) {                                         // YES si se pudo leer
    id ctx = AZAWAContext(), lib = OK(ctx, wallpaperLibrary) ? [ctx wallpaperLibrary] : nil;
    if (!lib) return NO;
    BOOL changed = NO;
    @try {
        id cs = OK(lib, colorScheme) ? [lib colorScheme] : nil;
        for (int dark = 0; dark < 2; dark++) {
            UITraitCollection *t = [UITraitCollection traitCollectionWithUserInterfaceStyle:dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight];
            id img = dark ? (OK(lib, wallpaperImageDark) ? [lib wallpaperImageDark] : nil) : (OK(lib, wallpaperImageLight) ? [lib wallpaperImageLight] : nil);
            id back = dark ? (OK(lib, chatBackgroundColorDark) ? [lib chatBackgroundColorDark] : nil) : (OK(lib, chatBackgroundColorLight) ? [lib chatBackgroundColorLight] : nil);
            AZAWallLook *l = [AZAWallLook new];
            l.image = [img isKindOfClass:UIImage.class] && [img size].width > 8 ? img : nil;
            l.back = AZAFlat(back, t) ?: AZAFlat(OK(cs, chatBackgroundWallpaper) ? [cs chatBackgroundWallpaper] : nil, t) ?: (dark ? UIColor.blackColor : UIColor.whiteColor);
            id ink = OK(cs, chatForegroundWallpaper) ? [cs chatForegroundWallpaper] : nil;
            l.ink = [ink isKindOfClass:UIColor.class] ? [ink resolvedColorWithTraitCollection:t] : nil;
            AZAWallLook *old = gLook[dark];
            if (!old || old.image != l.image || ![old.back isEqual:l.back]) changed = YES;
            gLook[dark] = l;
        }
        UIColor *a = AZAFlat(OK(cs, accent) ? [cs accent] : nil, UIScreen.mainScreen.traitCollection);
        CGFloat r = 0, g = 0, b = 0, z = 0;
        [a getRed:&r green:&g blue:&b alpha:&z];
        if (a && g > r * 1.12 && g >= b * 0.85) a = nil;            // el verde de siempre: no hay nada que cambiar
        if (a != gTint && ![a isEqual:gTint]) {
            gTint = a;
            if (a) [NSUserDefaults.standardUserDefaults setObject:@[@(r), @(g), @(b)] forKey:kTint]; else [NSUserDefaults.standardUserDefaults removeObjectForKey:kTint];
            AZAAccentAgain();
            changed = YES;
        }
    } @catch (NSException *e) { AZALog(@"🖼️ tema: %@", e.name); return NO; }
    if (changed) {
        AZAWallLook *d = gLook[1];
        CGFloat r = 0, g = 0, b = 0, z = 0;
        [d.back getRed:&r green:&g blue:&b alpha:&z];
        AZALog(@"🖼️ tema: imagen %.0fx%.0f%@, fondo %02X%02X%02X, acento %@", d.image.size.width, d.image.size.height, d.image.renderingMode == UIImageRenderingModeAlwaysTemplate ? @" (plantilla)" : @"",
               (int)(r * 255), (int)(g * 255), (int)(b * 255), gTint ? @"propio" : @"el normal");
    }
    return YES;
}

#pragma mark - Colores de las filas

static UIColor *AZAMix(UIColor *a, UIColor *b, CGFloat k) {
    CGFloat r, g, bl, z, r2, g2, b2, z2;
    if (![a getRed:&r green:&g blue:&bl alpha:&z] || ![b getRed:&r2 green:&g2 blue:&b2 alpha:&z2]) return a;
    return [UIColor colorWithRed:r + (r2 - r) * k green:g + (g2 - g) * k blue:bl + (b2 - bl) * k alpha:1];
}
static UIColor *gPlainRow, *gCard;
static void AZAColorsMake(void) {
    gPlainRow = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        AZAWallLook *l = gLook[t.userInterfaceStyle == UIUserInterfaceStyleDark];
        return l.image ? UIColor.clearColor : l.back ?: UIColor.clearColor;
    }];
    gCard = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        BOOL dark = t.userInterfaceStyle == UIUserInterfaceStyleDark;
        AZAWallLook *l = gLook[dark];
        UIColor *c = AZAMix(l.back ?: UIColor.blackColor, UIColor.whiteColor, dark ? 0.1 : 0.72);
        return l.image ? [c colorWithAlphaComponent:0.78] : c;
    }];
}

// Una superficie: opaca y sin color propio (blanco, negro o gris). Lo que tenga color se respeta
static BOOL AZASurface(UIColor *c, UITraitCollection *t) {
    CGFloat r, g, b, a;
    if (!c || ![[c resolvedColorWithTraitCollection:t] getRed:&r green:&g blue:&b alpha:&a] || a < 0.9) return NO;
    CGFloat hi = MAX(r, MAX(g, b)), lo = MIN(r, MIN(g, b));
    return hi - lo < 0.07 && (t.userInterfaceStyle == UIUserInterfaceStyleDark ? hi < 0.14 : lo > 0.91);      // más claro que eso es el gris de "tocado"
}
static char kRow;                                                  // en la celda: el color que le toca
static void (*oBack)(id, SEL, UIColor *), (*oSwipeBack)(id, SEL, UIColor *);
static void AZAPaintIn(UIView *v, CGSize all, int deep) {           // capas opacas del tamaño de la fila
    for (UIView *s in v.subviews) {
        if (s.bounds.size.width < all.width * 0.9 || s.bounds.size.height < all.height * 0.8) continue;
        if (AZASurface(s.backgroundColor, s.traitCollection)) s.backgroundColor = UIColor.clearColor;
        if (deep > 0) AZAPaintIn(s, all, deep - 1);
    }
}
static void AZAPaintRow(UIView *row, BOOL card) {
    UIColor *c = card ? gCard : gPlainRow;
    BOOL cell = [row isKindOfClass:UITableViewCell.class];
    UIView *inside = cell ? ((UITableViewCell *)row).contentView : [row isKindOfClass:UITableViewHeaderFooterView.class] ? ((UITableViewHeaderFooterView *)row).contentView : nil;
    if (!inside) { if (AZASurface(row.backgroundColor, row.traitCollection)) row.backgroundColor = UIColor.clearColor; return; }
    objc_setAssociatedObject(row, &kRow, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIBackgroundConfiguration *bc = cell ? ((UITableViewCell *)row).backgroundConfiguration : ((UITableViewHeaderFooterView *)row).backgroundConfiguration;
    if (!cell) {
        if (bc.backgroundColor && AZASurface(bc.backgroundColor, row.traitCollection)) { bc = [bc copy]; bc.backgroundColor = UIColor.clearColor; ((UITableViewHeaderFooterView *)row).backgroundConfiguration = bc; }
        UIView *b = ((UITableViewHeaderFooterView *)row).backgroundView;
        if (AZASurface(b.backgroundColor, row.traitCollection)) b.backgroundColor = UIColor.clearColor;
    } else if (bc) {
        if (!bc.backgroundColor || AZASurface(bc.backgroundColor, row.traitCollection)) { bc = [bc copy]; bc.backgroundColor = c; ((UITableViewCell *)row).backgroundConfiguration = bc; }
    } else row.backgroundColor = c;
    if (AZASurface(inside.backgroundColor, row.traitCollection)) inside.backgroundColor = UIColor.clearColor;
    AZAPaintIn(inside, row.bounds.size, 1);
}
// WhatsApp le vuelve a poner su fondo a la celda al tocarla o reciclarla
static UIColor *AZAOwn(UIView *cell, UIColor *c) {
    UIColor *mine = objc_getAssociatedObject(cell, &kRow);
    return mine && c != mine && AZAPrefOn(@"theme_all") && AZASurface(c, cell.traitCollection) ? mine : c;
}
static void nBack(id self, SEL _cmd, UIColor *c) { oBack(self, _cmd, AZAOwn(self, c)); }
static void nSwipeBack(id self, SEL _cmd, UIColor *c) { oSwipeBack(self, _cmd, AZAOwn(self, c)); }

#pragma mark - El fondo

@interface AZAWallView : UIView
- (void)show;
@end
@implementation AZAWallView { UIImageView *_pic; UIView *_veil; }
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.clipsToBounds = YES; self.userInteractionEnabled = NO;
    _pic = [[UIImageView alloc] initWithFrame:self.bounds]; _veil = [[UIView alloc] initWithFrame:self.bounds];
    _pic.contentMode = UIViewContentModeScaleAspectFill;
    for (UIView *v in @[_pic, _veil]) { v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; [self addSubview:v]; }
    [self show];
    return self;
}
- (void)show {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    AZAWallLook *l = gLook[dark];
    self.backgroundColor = l.back;
    _pic.image = l.image;
    _pic.tintColor = l.ink;
    BOOL drawn = l.image.renderingMode == UIImageRenderingModeAlwaysTemplate;      // dibujitos: ya son suaves
    NSInteger n = [NSUserDefaults.standardUserDefaults integerForKey:@"aza_wall_veil"];       // 0 normal, 1 suave, 2 fuerte
    CGFloat a = !l.image || drawn ? 0 : n == 1 ? 0.7 : n == 2 ? 0.25 : 0.5;
    _veil.backgroundColor = [(dark ? UIColor.blackColor : UIColor.whiteColor) colorWithAlphaComponent:a];
}
- (void)traitCollectionDidChange:(UITraitCollection *)old { [super traitCollectionDidChange:old]; [self show]; }
@end

static UITableView *AZATable(UIViewController *vc) {
    id t = OK(vc, tableView) ? [(id)vc tableView] : nil;
    return [t isKindOfClass:UITableView.class] ? t : nil;
}
static NSHashTable<UIViewController *> *gOn;
static void AZADress(UIViewController *vc) {
    UITableView *t = AZATable(vc);
    if (!t) return;
    if (!AZAPrefOn(@"theme_all")) {
        if ([t.backgroundView isKindOfClass:AZAWallView.class]) { t.backgroundView = nil; [t reloadData]; }
        return;
    }
    if (!AZARead() || !gLook[1]) return;
    AZABootMark();
    if ([t.backgroundView isKindOfClass:AZAWallView.class]) [(AZAWallView *)t.backgroundView show];
    else if (!t.backgroundView) {
        t.backgroundView = [[AZAWallView alloc] initWithFrame:t.bounds];
        [gOn addObject:vc];
        AZALog(@"🖼️ tema puesto en %@", NSStringFromClass(vc.class));
    }
    BOOL card = t.style != UITableViewStylePlain;
    for (UITableViewCell *c in t.visibleCells) AZAPaintRow(c, card);
}
void AZAWallRefresh(void) { for (UIViewController *v in gOn.allObjects) AZADress(v); }

#pragma mark - Ganchos

static NSMutableDictionary<NSString *, NSValue *> *gOld;            // "Clase selector" -> el original
static void *AZAOld(id self, SEL s) {
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
        NSValue *v = gOld[[NSString stringWithFormat:@"%s %s", class_getName(c), sel_getName(s)]];
        if (v) return v.pointerValue;
    }
    return NULL;
}
static void nWill(UIViewController *self, SEL s, BOOL a) { void (*o)(id, SEL, BOOL) = AZAOld(self, s); if (o) o(self, s, a); AZADress(self); }
static void AZARow(id self, UITableView *t, UIView *v) {
    if (gLook[1] && AZAPrefOn(@"theme_all") && [t.backgroundView isKindOfClass:AZAWallView.class]) AZAPaintRow(v, t.style != UITableViewStylePlain);
}
static void nCell(id self, SEL s, UITableView *t, UITableViewCell *c, NSIndexPath *ip) { void (*o)(id, SEL, id, id, id) = AZAOld(self, s); if (o) o(self, s, t, c, ip); AZARow(self, t, c); }
static void nHead(id self, SEL s, UITableView *t, UIView *v, NSInteger n) { void (*o)(id, SEL, id, id, NSInteger) = AZAOld(self, s); if (o) o(self, s, t, v, n); AZARow(self, t, v); }
static void AZAPut(Class c, SEL s, void *to, const char *types) {
    Method m = class_getInstanceMethod(c, s);
    if (m && strcmp(method_getTypeEncoding(m) ?: "", types)) { AZALog(@"🖼️ tema: cambió %s", sel_getName(s)); return; }
    if (m) gOld[[NSString stringWithFormat:@"%s %s", class_getName(c), sel_getName(s)]] = [NSValue valueWithPointer:method_getImplementation(m)];
    if (!class_addMethod(c, s, (IMP)to, types)) method_setImplementation(m, (IMP)to);
}
static void AZASwap(const char *cls, SEL s, void *to, void **old) {
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", "v24@0:8@16")) return;
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)to, "v24@0:8@16")) method_setImplementation(m, (IMP)to);
}

// Solo se engancha si está prendida: a quien no la usa no le cambia nada
static void AZAWallHooks(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    gOld = [NSMutableDictionary dictionary];
    gOn = [NSHashTable weakObjectsHashTable];
    AZAColorsMake();
    for (NSString *n in AZAScreens()) {
        Class c = NSClassFromString(n);
        if (![c isSubclassOfClass:UIViewController.class]) { AZALog(@"🖼️ tema: no está %@", n); continue; }
        AZAPut(c, @selector(viewWillAppear:), (void *)nWill, "v20@0:8B16");
        AZAPut(c, @selector(viewDidAppear:), (void *)nWill, "v20@0:8B16");
        AZAPut(c, @selector(tableView:willDisplayCell:forRowAtIndexPath:), (void *)nCell, "v40@0:8@16@24@32");
        AZAPut(c, @selector(tableView:willDisplayHeaderView:forSection:), (void *)nHead, "v40@0:8@16@24q32");
    }
    AZASwap("WACustomSwipeActionTableViewCell", @selector(setBackgroundColor:), (void *)nSwipeBack, (void **)&oSwipeBack);
    AZASwap("UITableViewCell", @selector(setBackgroundColor:), (void *)nBack, (void **)&oBack);
}
__attribute__((constructor)) static void AZAWallLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([d integerForKey:kBoot] >= 2) {
        [d removeObjectForKey:kBoot];
        [d setBool:NO forKey:@"theme_all"];
        AZALog(@"🖼️ tema: WhatsApp se cerró dos veces al abrir; opción apagada");
    }
    if (AZAPrefOn(@"theme_all")) AZAWallHooks();
}
