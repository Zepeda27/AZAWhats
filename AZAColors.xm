#import "AZAColors.h"
#import "AZATheme.h"
#import "AZAFonts.h"
#import "AZAWall.h"
#import "AZALog.h"
#import <objc/runtime.h>
#import <objc/message.h>

// =====================================================================
// AZAWhats — Temas y colores (color de acento)
// Reemplaza el VERDE de WhatsApp por el color elegido en todo lo que use
// tinte (íconos, botones, enlaces, selección). Incluye barra ajustable
// (UIColorPicker) para color personalizado.
// Llave: aza_accent_hex ("" = original).
// =====================================================================

static UIColor *gAccent = nil;   // cache; nil = original

static UIColor *AZAColorFromHex(NSString *hex) {
    if (hex.length < 6) return nil;
    unsigned int v = 0;
    [[NSScanner scannerWithString:hex] scanHexInt:&v];
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1.0];
}

static NSString *AZAHexFromColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return @"";
    return [NSString stringWithFormat:@"%02X%02X%02X",
            (int)round(r * 255), (int)round(g * 255), (int)round(b * 255)];
}

static void AZAAccentReload(void) {
    NSString *hex = [[NSUserDefaults standardUserDefaults] stringForKey:@"aza_accent_hex"];
    gAccent = hex.length ? AZAColorFromHex(hex) : AZAWallAccent();      // sin color propio: el del tema, si se ve en todas partes
}

// ¿Este color es el verde/teal de acento de WhatsApp?
// Lee los componentes por CGColor (más robusto que getRed: con colores
// modernos P3 / dinámicos, que a veces hacían fallar la lectura).
static BOOL AZAIsAccentGreen(UIColor *c) {
    if (!c) return NO;
    CGColorRef cg = c.CGColor;
    if (!cg) return NO;
    size_t n = CGColorGetNumberOfComponents(cg);
    const CGFloat *comp = CGColorGetComponents(cg);
    if (!comp) return NO;
    CGFloat r, g, b, a = 1.0;
    if (n >= 4) { r = comp[0]; g = comp[1]; b = comp[2]; a = comp[3]; }
    else if (n == 2) { r = g = b = comp[0]; a = comp[1]; }   // escala de grises
    else return NO;
    if (a < 0.30) return NO;
    // verde/teal dominante (tolerante a P3)
    return (g > 0.42 && g >= r * 1.12 && g >= b * 0.85 && r < 0.78);
}

static void AZARepaintBars(void);
static void AZAApplyToAllWindows(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        w.tintColor = gAccent;   // nil = por defecto
        [w setNeedsLayout];
    }
    AZARepaintBars();
}

extern "C" void AZAAccentAgain(void) { AZAAccentReload(); AZAApplyToAllWindows(); }

// Reemplazo del verde en CUALQUIER vista que lo use como tinte o fondo.
%hook UIView
- (UIColor *)tintColor {
    UIColor *o = %orig;
    if (gAccent && AZAIsAccentGreen(o)) return gAccent;
    return o;
}
- (void)setBackgroundColor:(UIColor *)color {
    if (gAccent && AZAIsAccentGreen(color)) { %orig(gAccent); return; }
    %orig(color);
}
%end

// Botones de vidrio de iOS 26 (el + de Chats): no usan el fondo de la vista, el verde
// va en el botón de la barra, en el vidrio o en la configuración del botón.
static NSHashTable *gGreens;             // botones de barra que WhatsApp pintó de verde
static char kGreen;                      // su color original, por si se cambia el tema
static UIColor *AZASwapGreen(UIColor *c, const char *where) {
    if (!gAccent || !AZAIsAccentGreen(c)) return c;
    static NSMutableSet *told;
    if (!told) told = [NSMutableSet set];
    if (NSThread.isMainThread && ![told containsObject:@(where)]) { [told addObject:@(where)]; AZALog(@"🎨 verde al color del tema: %s", where); }
    return gAccent;
}
%hook UIBarButtonItem
- (void)setTintColor:(UIColor *)color {
    BOOL green = AZAIsAccentGreen(color);
    if (green || objc_getAssociatedObject(self, &kGreen)) {
        objc_setAssociatedObject(self, &kGreen, green ? color : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (green) { if (!gGreens) gGreens = [NSHashTable weakObjectsHashTable]; [gGreens addObject:self]; }
    }
    %orig(AZASwapGreen(color, "botón de la barra"));
}
%end
%hook UIBackgroundConfiguration
- (void)setBackgroundColor:(UIColor *)color { %orig(AZASwapGreen(color, "fondo de botón")); }
%end
// Estas clases no existen en todos los iOS: se buscan al arrancar
static void (*oBase)(id, SEL, UIColor *);
static void nBase(id self, SEL _cmd, UIColor *c) { oBase(self, _cmd, AZASwapGreen(c, "botón")); }
static void (*oGlass)(id, SEL, UIColor *);
static void nGlass(id self, SEL _cmd, UIColor *c) { oGlass(self, _cmd, AZASwapGreen(c, "vidrio")); }
static void AZAHookColor(const char *cls, SEL s, IMP to, IMP *old) {
    Class c = objc_getClass(cls);
    if ([c instancesRespondToSelector:s]) MSHookMessageEx(c, s, to, old);
}

// Filtros de Chats (Todos, No leídos…): el elegido va en verde oscuro con letra verde clara.
// Se le cambia solo el tono; lo claro sigue claro y lo oscuro, oscuro.
static BOOL AZAGreenish(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    return [c getRed:&r green:&g blue:&b alpha:&a] && a > 0.08 && g > r * 1.1 && g > b * 1.08 && g - MIN(r, b) > 0.06;
}
static UIColor *AZATone(UIColor *c) {
    CGFloat h, s, v, a, h2, s2, v2, a2;
    if (![c getHue:&h saturation:&s brightness:&v alpha:&a] || ![gAccent getHue:&h2 saturation:&s2 brightness:&v2 alpha:&a2]) return c;
    return [UIColor colorWithHue:h2 saturation:MIN(1, s * MIN(1.25, s2 * 1.4)) brightness:v < 0.5 ? MIN(1, v * 1.15) : v alpha:a];
}
static void AZAPaintChip(UIView *v, int depth) {
    UITraitCollection *tc = v.traitCollection;
    UIColor *back = [v.backgroundColor resolvedColorWithTraitCollection:tc];
    if (AZAGreenish(back)) v.backgroundColor = AZATone(back);
    if (v.layer.borderWidth > 0 && v.layer.borderColor) {
        UIColor *line = [UIColor colorWithCGColor:v.layer.borderColor];
        if (AZAGreenish(line)) v.layer.borderColor = AZATone(line).CGColor;
    }
    if ([v isKindOfClass:UILabel.class]) {
        UIColor *ink = [((UILabel *)v).textColor resolvedColorWithTraitCollection:tc];
        if (AZAGreenish(ink)) ((UILabel *)v).textColor = AZATone(ink);
    } else if ([v isKindOfClass:UIImageView.class]) {
        UIColor *ink = [v.tintColor resolvedColorWithTraitCollection:tc];
        if (AZAGreenish(ink)) v.tintColor = AZATone(ink);
    } else if ([v isKindOfClass:UIVisualEffectView.class]) {
        UIVisualEffect *fx = ((UIVisualEffectView *)v).effect;
        SEL get = @selector(tintColor), put = @selector(setTintColor:);
        if ([fx respondsToSelector:get] && [fx respondsToSelector:put]) {
            UIColor *tint = [((UIColor *(*)(id, SEL))objc_msgSend)(fx, get) resolvedColorWithTraitCollection:tc];
            if (AZAGreenish(tint)) {
                UIVisualEffect *own = [fx copy];
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(own, put, AZATone(tint));
                ((UIVisualEffectView *)v).effect = own;
            }
        }
    }
    if (depth > 0) for (UIView *s in v.subviews) AZAPaintChip(s, depth - 1);
}
static void (*oChip)(id, SEL);
static void nChip(UIView *self, SEL _cmd) {
    oChip(self, _cmd);
    if (gAccent && !AZAGreenish(gAccent)) AZAPaintChip(self, 5);     // con un tema verde ya combina (y no se repite sin fin)
}

// El + se vuelve a mirar cada vez que aparece Chats
@interface WAChatListViewController : UIViewController
- (UIBarButtonItem *)chatListNavigationComposeButton;
@end
static __weak UIBarButtonItem *gPlus;
static void AZAPaintPlus(void) {
    UIBarButtonItem *b = gPlus;
    if (![b isKindOfClass:UIBarButtonItem.class]) return;
    UIColor *own = objc_getAssociatedObject(b, &kGreen);
    static char kMine;                   // lo pintamos sin que WhatsApp le hubiera puesto color
    if (own) return;                     // ese ya pasa por setTintColor
    BOOL mine = objc_getAssociatedObject(b, &kMine) != nil;
    if (gAccent && (mine || !b.tintColor)) {
        objc_setAssociatedObject(b, &kMine, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (![b.tintColor isEqual:gAccent]) b.tintColor = gAccent;
    } else if (!gAccent && mine) {
        objc_setAssociatedObject(b, &kMine, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.tintColor = nil;
    }
}
%hook WAChatListViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (![self respondsToSelector:@selector(chatListNavigationComposeButton)]) return;
    gPlus = [self chatListNavigationComposeButton];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIBarButtonItem *b = gPlus;
        if (gAccent) AZALog(@"🎨 botón +: %@, estilo %ld, color %@, vista %@", b.class, (long)b.style, b.tintColor ? AZAHexFromColor(b.tintColor) : @"ninguno", b.customView.class);
    });
    AZAPaintPlus();
}
%end

static void AZARepaintBars(void) {        // al cambiar de tema, sin tener que cerrar WhatsApp
    for (UIBarButtonItem *b in gGreens.allObjects) {
        UIColor *own = objc_getAssociatedObject(b, &kGreen);
        if (own) b.tintColor = own;      // el gancho le pone el color nuevo
    }
    AZAPaintPlus();
}

// El botón + flotante y otros fondos pintan a nivel de capa (CALayer).
%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (gAccent && color) {
        UIColor *uc = [UIColor colorWithCGColor:color];
        if (AZAIsAccentGreen(uc)) { %orig(gAccent.CGColor); return; }
    }
    %orig(color);
}
%end

// El botón + flotante usa un DEGRADADO verde (CAGradientLayer).
%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    if (gAccent && colors.count) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:colors.count];
        BOOL changed = NO;
        for (id cg in colors) {
            CGColorRef ref = (__bridge CGColorRef)cg;
            UIColor *uc = ref ? [UIColor colorWithCGColor:ref] : nil;
            if (uc && AZAIsAccentGreen(uc)) { [out addObject:(id)gAccent.CGColor]; changed = YES; }
            else { [out addObject:cg]; }
        }
        if (changed) { %orig(out); return; }
    }
    %orig(colors);
}
%end

%hook UIWindow
- (void)becomeKeyWindow { %orig; if (gAccent) self.tintColor = gAccent; }
- (void)makeKeyAndVisible { %orig; if (gAccent) self.tintColor = gAccent; }
%end

// Barra de abajo: pintar el ícono/pestaña seleccionada con el acento.
%hook UITabBar
- (void)layoutSubviews {
    %orig;
    if (gAccent) self.tintColor = gAccent;
}
%end

%ctor {
    AZAAccentReload();
    %init;
    AZAHookColor("UIButtonConfiguration", @selector(setBaseBackgroundColor:), (IMP)nBase, (IMP *)&oBase);
    AZAHookColor("_TtC11WDSControlsP33_871E2A4076591101AD4EC8A2A94FDE1C11ChipControl", @selector(layoutSubviews), (IMP)nChip, (IMP *)&oChip);
    AZAHookColor("UIGlassEffect", @selector(setTintColor:), (IMP)nGlass, (IMP *)&oGlass);
    [[NSNotificationCenter defaultCenter]
        addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
        usingBlock:^(NSNotification *n) { AZAAccentReload(); }];
    dispatch_async(dispatch_get_main_queue(), ^{ AZAApplyToAllWindows(); });
}

// ---- lista de colores ----
static NSArray *AZAColorList(void) {
    return @[ @[ @"Verde WhatsApp", @"25D366" ], @[ @"Dorado AZA", @"C8A032" ],
              @[ @"Azul", @"0A84FF" ], @[ @"Turquesa", @"30B0C7" ],
              @[ @"Índigo", @"5E5CE6" ], @[ @"Morado", @"AF52DE" ],
              @[ @"Rosa", @"FF2D55" ], @[ @"Rojo", @"FF3B30" ],
              @[ @"Naranja", @"FF9500" ], @[ @"Amarillo", @"FFCC00" ],
              @[ @"Menta", @"00C7A3" ], @[ @"Grafito", @"8E8E93" ] ];
}

static UIImage *AZASwatch(UIColor *c) {
    CGSize sz = CGSizeMake(34, 34);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
    [c setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 34, 34) cornerRadius:8] fill];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@interface AZAColorsController () <UIColorPickerViewControllerDelegate>
@end

@implementation AZAColorsController {
    NSArray *_colors;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [AZATheme styleTable:self.tableView];
    self.title = [AZATheme t:@"Temas y colores" en:@"Themes & colors"];
    self.tableView.rowHeight = 56;
    NSMutableArray *a = [NSMutableArray arrayWithObject:[NSNull null]]; // original
    [a addObjectsFromArray:AZAColorList()];
    [a addObject:@"custom"];                                           // barra ajustable
    _colors = a;
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(azaClose)];
}
- (void)azaClose { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; AZAFontsSetMenuOpen(YES); }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; AZAFontsSetMenuOpen(NO); }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _colors.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
    c.backgroundColor = [AZATheme card];
    c.accessoryType = UITableViewCellAccessoryNone;
    id item = _colors[ip.row];
    NSString *curHex = [[NSUserDefaults standardUserDefaults] stringForKey:@"aza_accent_hex"] ?: @"";

    if (item == [NSNull null]) {
        c.textLabel.text = [AZATheme t:@"Original (sin cambio)" en:@"Original (no change)"];
        c.imageView.image = AZASwatch([UIColor colorWithWhite:0.4 alpha:0.3]);
        if (curHex.length == 0) c.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if ([item isEqual:@"custom"]) {
        c.textLabel.text = [AZATheme t:@"Personalizado (barra ajustable)" en:@"Custom (adjustable)"];
        c.imageView.image = AZASwatch([UIColor systemPurpleColor]);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        NSArray *pair = item;
        c.textLabel.text = pair[0];
        c.imageView.image = AZASwatch(AZAColorFromHex(pair[1]));
        if ([curHex isEqualToString:pair[1]]) c.accessoryType = UITableViewCellAccessoryCheckmark;
    }
    c.imageView.layer.cornerRadius = 8;
    c.imageView.layer.masksToBounds = YES;
    return c;
}

- (void)azaSetHex:(NSString *)hex {
    [[NSUserDefaults standardUserDefaults] setObject:(hex ?: @"") forKey:@"aza_accent_hex"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    AZAAccentReload();
    AZAApplyToAllWindows();
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    id item = _colors[ip.row];
    if ([item isEqual:@"custom"]) {
        UIColorPickerViewController *p = [UIColorPickerViewController new];
        p.delegate = self;
        p.selectedColor = gAccent ?: [UIColor systemGreenColor];
        [self presentViewController:p animated:YES completion:nil];
        return;
    }
    NSString *hex = (item == [NSNull null]) ? @"" : ((NSArray *)item)[1];
    [self azaSetHex:hex];
}

// ---- UIColorPicker (barra ajustable) ----
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc {
    [self azaSetHex:AZAHexFromColor(vc.selectedColor)];
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc {
    [self azaSetHex:AZAHexFromColor(vc.selectedColor)];
}

@end
