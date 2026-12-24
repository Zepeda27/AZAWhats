#import "AZABubbles.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <limits.h>
#import <QuartzCore/QuartzCore.h>
#import "AZACards.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Burbujas a tu gusto (bubble_custom)
// Los globitos de los mensajes los dibuja WDSBubbleView. El color sale de sus capas internas
// (bodyLayer / gradientLayer) y la FORMA de una máscara CAShapeLayer que se arma en layoutSubviews.
// En vez de pelear con el Swift (el color y la curva se calculan y cachean adentro), enganchamos
// layoutSubviews y, DESPUÉS del original, pintamos el relleno y le ponemos un rectángulo redondeado
// como máscara. Solo pinta: no toca el texto ni el envío. La otra persona ve sus burbujas normales.
// (ivars/nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kOut = @"aza_bubble_hex", *const kIn = @"aza_bubble_in_hex", *const kCorner = @"aza_bubble_corner";
static NSUserDefaults *DEF(void) { return NSUserDefaults.standardUserDefaults; }

static UIColor *AZAHexColor(NSString *hex) {
    if (hex.length < 6) return nil;
    unsigned v = 0;
    [[NSScanner scannerWithString:hex] scanHexInt:&v];
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1];
}
static NSString *AZAColorHex(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return @"";
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)round(r * 255), (int)round(g * 255), (int)round(b * 255)];
}
static UIColor *AZAOutColor(void) { return AZAPrefOn(@"bubble_custom") ? AZAHexColor([DEF() stringForKey:kOut]) : nil; }
static UIColor *AZAInColor(void) { return AZAPrefOn(@"bubble_custom") ? AZAHexColor([DEF() stringForKey:kIn]) : nil; }

#pragma mark - Ganchos (color y forma, a nivel de vista)

// Color de salida/entrada del sistema (categoría de WDSColorScheme). Sigue aquí por si alguna
// pantalla sí usa este getter; la burbuja del chat no lo llama, así que el trabajo real va abajo.
static UIColor *(*oOut)(id, SEL), *(*oIn)(id, SEL);
static UIColor *nOut(id self, SEL _cmd) { UIColor *c = AZAOutColor(); return c ?: oOut(self, _cmd); }
static UIColor *nIn(id self, SEL _cmd) { UIColor *c = AZAInColor(); return c ?: oIn(self, _cmd); }

// ivars de WDSBubbleView (resueltos por NOMBRE en carga; aguanta que cambien los offsets por versión)
static Ivar gIvBody = NULL, gIvGrad = NULL, gIvBorder = NULL;
static ptrdiff_t gOffDir = -1;
// Qué burbuja es "tuya" (saliente): se aprende de la primera que vemos, comparando su color con el del sistema.
static long gAnchorDir = LONG_MIN;
static BOOL gAnchorOut = NO, gLearned = NO;

static CGFloat AZADist(UIColor *a, UIColor *b) {
    CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
    if (!a || !b || ![a getRed:&r1 green:&g1 blue:&b1 alpha:&a1] || ![b getRed:&r2 green:&g2 blue:&b2 alpha:&a2]) return 1e18;
    return (r1 - r2) * (r1 - r2) + (g1 - g2) * (g1 - g2) + (b1 - b2) * (b1 - b2);
}
static UIColor *AZASysColor(SEL s, UITraitCollection *tc) {
    Class k = objc_getClass("WDSColor");
    if (![k respondsToSelector:s]) return nil;
    UIColor *c = ((UIColor *(*)(id, SEL))objc_msgSend)(k, s);
    if (tc && [c respondsToSelector:@selector(resolvedColorWithTraitCollection:)]) c = [c resolvedColorWithTraitCollection:tc];
    return c;
}
static double AZARadiusForBounds(CGRect b) {
    double h = CGRectGetHeight(b), w = CGRectGetWidth(b), lim = MIN(w, h) / 2;
    switch ([DEF() integerForKey:kCorner]) {            // 0 normal, 1 cuadradas, 2 redondas, 3 muy redondas
        case 1: return MIN(3.0, lim);
        case 2: return MIN(18.0, lim);
        case 3: return MIN(30.0, lim);
        default: return -1;
    }
}
// Sustituye la máscara de una capa por un rectángulo redondeado (quita la colita; forma pareja)
static void AZAMaskRounded(CALayer *lyr) {
    if (!lyr || CGRectIsEmpty(lyr.bounds)) return;
    double r = AZARadiusForBounds(lyr.bounds);
    if (r < 0) return;
    CAShapeLayer *m = [lyr.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)lyr.mask : [CAShapeLayer layer];
    m.frame = lyr.bounds;
    m.path = [UIBezierPath bezierPathWithRoundedRect:lyr.bounds cornerRadius:r].CGPath;
    if (lyr.mask != m) lyr.mask = m;
}

static void (*oLayout)(id, SEL);
static void nLayout(id self, SEL _cmd) {
    oLayout(self, _cmd);
    if (!AZAPrefOn(@"bubble_custom")) return;

    CALayer *body = gIvBody ? object_getIvar(self, gIvBody) : nil;
    CALayer *grad = gIvGrad ? object_getIvar(self, gIvGrad) : nil;
    CALayer *bord = gIvBorder ? object_getIvar(self, gIvBorder) : nil;
    long dir = gOffDir < 0 ? 0 : *(long *)((char *)(__bridge void *)self + gOffDir);

    // Aprender (una vez) qué valor de 'direction' es el tuyo, con el color original todavía puesto.
    if (!gLearned && body.backgroundColor) {
        UITraitCollection *tc = [self isKindOfClass:UIView.class] ? [(UIView *)self traitCollection] : nil;
        UIColor *refOut = AZASysColor(@selector(bubbleSurfaceOutgoing), tc);
        UIColor *refIn = AZASysColor(@selector(bubbleSurfaceIncoming), tc);
        UIColor *cur = [UIColor colorWithCGColor:body.backgroundColor];
        if (refOut && refIn) {
            gAnchorDir = dir; gAnchorOut = (AZADist(cur, refOut) <= AZADist(cur, refIn)); gLearned = YES;
            AZALog(@"🫧 burbujas: aprendido dir=%ld es %@ (body=%@)", dir, gAnchorOut ? @"saliente" : @"entrante", cur);
        }
    }
    BOOL outgoing = !gLearned ? YES : (dir == gAnchorDir ? gAnchorOut : !gAnchorOut);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIColor *col = AZAHexColor([DEF() stringForKey:outgoing ? kOut : kIn]);
    if (col && gLearned) {                              // solo tras aprender la dirección, para no ensuciar el color original
        if (body) body.backgroundColor = col.CGColor;
        if ([grad isKindOfClass:CAGradientLayer.class]) ((CAGradientLayer *)grad).colors = @[(id)col.CGColor, (id)col.CGColor];
        else if (grad) grad.backgroundColor = col.CGColor;
    }
    if ([DEF() integerForKey:kCorner] != 0) { AZAMaskRounded(body); AZAMaskRounded(grad); AZAMaskRounded(bord); }
    [CATransaction commit];

    static dispatch_once_t once;
    dispatch_once(&once, ^{ AZALog(@"🫧 burbujas: capas body=%@ grad=%@ bord=%@ máscara=%@", [body class], [grad class], [bord class], [body.mask class]); });
}

static BOOL AZAHook(const char *cls, SEL s, void *to, void **old, const char *types) {
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) { AZALog(@"🫧 burbujas: no está %s (%s)", sel_getName(s), c ? (method_getTypeEncoding(m) ?: "falta") : "clase falta"); return NO; }
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)to, types)) method_setImplementation(m, (IMP)to);
    return YES;
}
// Fuerza un relayout de las burbujas visibles para aplicar el cambio sin reabrir el chat
static void AZABubblesRefresh(void) {
    Class bv = objc_getClass("WDSBubbleView");
    if (!bv) return;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if ([v isKindOfClass:bv]) { [v setNeedsLayout]; [v layoutIfNeeded]; }
                [stack addObjectsFromArray:v.subviews];
            }
        }
    }
}

__attribute__((constructor)) static void AZABubblesLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    Class bv = objc_getClass("WDSBubbleView");
    gIvBody = bv ? class_getInstanceVariable(bv, "bodyLayer") : NULL;
    gIvGrad = bv ? class_getInstanceVariable(bv, "gradientLayer") : NULL;
    gIvBorder = bv ? class_getInstanceVariable(bv, "borderLayer") : NULL;
    Ivar iD = bv ? class_getInstanceVariable(bv, "direction") : NULL;
    gOffDir = iD ? ivar_getOffset(iD) : -1;
    BOOL a = AZAHook("WDSColorScheme", @selector(bubbleSurfaceOutgoing), (void *)nOut, (void **)&oOut, "@16@0:8");
    BOOL b = AZAHook("WDSColorScheme", @selector(bubbleSurfaceIncoming), (void *)nIn, (void **)&oIn, "@16@0:8");
    BOOL L = AZAHook("WDSBubbleView", @selector(layoutSubviews), (void *)nLayout, (void **)&oLayout, "v16@0:8");
    AZALog(@"🫧 burbujas: cargado layout=%d color=%d in=%d  body=%d grad=%d border=%d dir@%td", L, a, b, gIvBody != NULL, gIvGrad != NULL, gIvBorder != NULL, gOffDir);
}

#pragma mark - Pantalla

@interface AZABubblesController () <UIColorPickerViewControllerDelegate>
@end
@implementation AZABubblesController { BOOL _pickingIncoming; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Burbujas a tu gusto", @"Bubbles your way");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 58;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? T(@"Color", @"Color") : T(@"Forma", @"Shape"); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 1 ? T(@"Así se ven en tu pantalla. La otra persona ve sus burbujas de siempre. Con esquinas a tu gusto, la colita se quita.", @"This is how they look on your screen. The other person sees their usual bubbles. Custom corners drop the tail.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c;
    if (ip.section == 0) {
        BOOL in = ip.row == 1;
        UIColor *col = in ? AZAHexColor([DEF() stringForKey:kIn]) : AZAHexColor([DEF() stringForKey:kOut]);
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        dot.backgroundColor = col ?: [AZATheme separator];
        dot.layer.cornerRadius = 13; dot.layer.borderWidth = col ? 0 : 1; dot.layer.borderColor = UIColor.separatorColor.CGColor;
        [dot.widthAnchor constraintEqualToConstant:26].active = YES; [dot.heightAnchor constraintEqualToConstant:26].active = YES;
        c = AZACardRow(in ? @"bubble.left" : @"bubble.right.fill", [AZATheme accent], in ? T(@"Color de los que llegan", @"Incoming color") : T(@"Color de tus mensajes", @"Your messages' color"),
                       UIColor.labelColor, nil, col ? nil : T(@"Normal", @"Default"), @[dot, AZAArrow()]);
    } else {
        NSInteger n = [DEF() integerForKey:kCorner];
        NSString *v = @[T(@"Normal", @"Normal"), T(@"Cuadradas", @"Square"), T(@"Redondas", @"Round"), T(@"Muy redondas", @"Very round")][MIN(3, MAX(0, n))];
        c = AZACardRow(@"square.on.square", [AZATheme accent], T(@"Redondeo de las esquinas", @"Corner roundness"), UIColor.labelColor, nil, v, @[AZAArrow()]);
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        _pickingIncoming = ip.row == 1;
        UIColorPickerViewController *p = [UIColorPickerViewController new];
        p.delegate = self;
        UIColor *cur = AZAHexColor([DEF() stringForKey:_pickingIncoming ? kIn : kOut]);
        if (cur) p.selectedColor = cur;
        [self presentViewController:p animated:YES completion:nil];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"Redondeo", @"Roundness") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *o = @[T(@"Normal", @"Normal"), T(@"Cuadradas", @"Square"), T(@"Redondas", @"Round"), T(@"Muy redondas", @"Very round")];
    for (NSInteger i = 0; i < 4; i++) [a addAction:[UIAlertAction actionWithTitle:o[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [DEF() setInteger:i forKey:kCorner];
        [self turnOn]; AZABubblesRefresh(); [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)turnOn { if (!AZAPrefSet(@"bubble_custom")) { [DEF() setBool:YES forKey:@"bubble_custom"]; [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:@"bubble_custom"]; } }
- (void)save:(UIColor *)c {
    [DEF() setObject:AZAColorHex(c) forKey:_pickingIncoming ? kIn : kOut];
    [self turnOn]; AZABubblesRefresh(); [self.tableView reloadData];
}
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc { [self save:vc.selectedColor]; }
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self save:vc.selectedColor]; }
@end
