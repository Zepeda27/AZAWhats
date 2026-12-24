#import "AZABubbles.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZACards.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Burbujas a tu gusto (bubble_custom)
// Los globitos de los mensajes en iOS 26 los dibuja WDSBubbleView, y su color sale del esquema
// WDSColorScheme (bubbleSurfaceOutgoing / bubbleSurfaceIncoming). Aquí se cambia ese color por el
// que elijas, y el redondeo de las esquinas por WDSBubbleView.bodyCornerRadius. Solo pinta: no
// toca el texto ni el envío. La otra persona ve sus burbujas normales; esto es solo en tu pantalla.
// Los ganchos devuelven lo original mientras esté apagado, así que no cambia nada para quien no lo use.
// (nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kOut = @"aza_bubble_hex", *const kIn = @"aza_bubble_in_hex", *const kCorner = @"aza_bubble_corner";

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
static UIColor *AZAOutColor(void) { return AZAPrefOn(@"bubble_custom") ? AZAHexColor([NSUserDefaults.standardUserDefaults stringForKey:kOut]) : nil; }
static UIColor *AZAInColor(void) { return AZAPrefOn(@"bubble_custom") ? AZAHexColor([NSUserDefaults.standardUserDefaults stringForKey:kIn]) : nil; }

#pragma mark - Ganchos (color y redondeo)

static UIColor *(*oOut)(id, SEL), *(*oIn)(id, SEL);
static UIColor *nOut(id self, SEL _cmd) {
    UIColor *c = AZAOutColor();
    static dispatch_once_t once; dispatch_once(&once, ^{ AZALog(@"🫧 burbujas: color de salida pedido (custom=%@, on=%d)", c ? @"sí" : @"no", AZAPrefOn(@"bubble_custom")); });
    return c ?: oOut(self, _cmd);
}
static UIColor *nIn(id self, SEL _cmd) { UIColor *c = AZAInColor(); return c ?: oIn(self, _cmd); }

// La esquina visible la decide el trazado del globito (BorderlessBubbleViewShapeLayout.outerCornerRadius);
// bodyCornerRadius es solo el del contenido. Se tocan los dos para que cuadre.
static double AZACornerFor(double o) {
    if (!AZAPrefOn(@"bubble_custom")) return o;
    switch ([NSUserDefaults.standardUserDefaults integerForKey:kCorner]) {       // 0 normal, 1 cuadradas, 2 redondas, 3 muy redondas
        case 1: return 3;
        case 2: return MAX(o, 20);
        case 3: return MAX(o, 30);
        default: return o;
    }
}
static double (*oRadius)(id, SEL);
static double nRadius(id self, SEL _cmd) { return AZACornerFor(oRadius(self, _cmd)); }
static double (*oOuter)(id, SEL);
static double nOuter(id self, SEL _cmd) { return AZACornerFor(oOuter(self, _cmd)); }
static id (*oMask)(id, SEL, CGSize);
static id nMask(id self, SEL _cmd, CGSize sz) {
    id orig = oMask(self, _cmd, sz);
    static dispatch_once_t once; dispatch_once(&once, ^{ AZALog(@"🫧 burbujas: máscara es %@ (%.0fx%.0f)", [orig class], sz.width, sz.height); });
    NSInteger n = [NSUserDefaults.standardUserDefaults integerForKey:kCorner];
    if (!AZAPrefOn(@"bubble_custom") || n == 0 || sz.width < 2 || sz.height < 2) return orig;
    double r = n == 1 ? 4 : n == 2 ? 20 : 30;
    r = MIN(r, MIN(sz.width, sz.height) / 2);
    if ([orig isKindOfClass:UIBezierPath.class]) return [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:r];
    return orig;                                                   // tipo inesperado: no arriesgar
}
static BOOL AZAHook(const char *cls, SEL s, void *to, void **old, const char *types) {
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) { AZALog(@"🫧 burbujas: no está %s (%s)", sel_getName(s), c ? (method_getTypeEncoding(m) ?: "falta") : "clase falta"); return NO; }
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)to, types)) method_setImplementation(m, (IMP)to);
    return YES;
}
// Repinta las burbujas que se ven, sin tener que reabrir el chat
static void AZABubblesRefresh(void) {
    Class bv = objc_getClass("WDSBubbleView");
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if ([v isKindOfClass:bv] && [v respondsToSelector:@selector(reloadIfNeeded)]) { [v setNeedsLayout]; ((void (*)(id, SEL))objc_msgSend)(v, @selector(reloadIfNeeded)); }
                [stack addObjectsFromArray:v.subviews];
            }
        }
    }
}

__attribute__((constructor)) static void AZABubblesLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    BOOL a = AZAHook("WDSColorScheme", @selector(bubbleSurfaceOutgoing), (void *)nOut, (void **)&oOut, "@16@0:8");
    BOOL b = AZAHook("WDSColorScheme", @selector(bubbleSurfaceIncoming), (void *)nIn, (void **)&oIn, "@16@0:8");
    BOOL c = AZAHook("WDSBubbleView", @selector(bodyCornerRadius), (void *)nRadius, (void **)&oRadius, "d16@0:8");
    BOOL d = AZAHook("BorderlessBubbleViewShapeLayout", @selector(outerCornerRadius), (void *)nOuter, (void **)&oOuter, "d16@0:8");
    BOOL e = AZAHook("WDSBubbleView", @selector(contentMaskPathForSize:), (void *)nMask, (void **)&oMask, "@32@0:8{CGSize=dd}16");
    AZALog(@"🫧 burbujas: cargado color=%d in=%d body=%d outer=%d mask=%d", a, b, c, d, e);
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
    return s == 1 ? T(@"Así se ven en tu pantalla. La otra persona ve sus burbujas de siempre.", @"This is how they look on your screen. The other person sees their usual bubbles.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c;
    if (ip.section == 0) {
        BOOL in = ip.row == 1;
        UIColor *col = in ? AZAHexColor([NSUserDefaults.standardUserDefaults stringForKey:kIn]) : AZAHexColor([NSUserDefaults.standardUserDefaults stringForKey:kOut]);
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        dot.backgroundColor = col ?: [AZATheme separator];
        dot.layer.cornerRadius = 13; dot.layer.borderWidth = col ? 0 : 1; dot.layer.borderColor = UIColor.separatorColor.CGColor;
        [dot.widthAnchor constraintEqualToConstant:26].active = YES; [dot.heightAnchor constraintEqualToConstant:26].active = YES;
        c = AZACardRow(in ? @"bubble.left" : @"bubble.right.fill", [AZATheme accent], in ? T(@"Color de los que llegan", @"Incoming color") : T(@"Color de tus mensajes", @"Your messages' color"),
                       UIColor.labelColor, nil, col ? nil : T(@"Normal", @"Default"), @[dot, AZAArrow()]);
    } else {
        NSInteger n = [NSUserDefaults.standardUserDefaults integerForKey:kCorner];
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
        UIColor *cur = AZAHexColor([NSUserDefaults.standardUserDefaults stringForKey:_pickingIncoming ? kIn : kOut]);
        if (cur) p.selectedColor = cur;
        [self presentViewController:p animated:YES completion:nil];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"Redondeo", @"Roundness") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *o = @[T(@"Normal", @"Normal"), T(@"Cuadradas", @"Square"), T(@"Redondas", @"Round"), T(@"Muy redondas", @"Very round")];
    for (NSInteger i = 0; i < 4; i++) [a addAction:[UIAlertAction actionWithTitle:o[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [NSUserDefaults.standardUserDefaults setInteger:i forKey:kCorner];
        [self turnOn]; AZABubblesRefresh(); [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)turnOn { if (!AZAPrefSet(@"bubble_custom")) { [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"bubble_custom"]; [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:@"bubble_custom"]; } }
- (void)save:(UIColor *)c {
    [NSUserDefaults.standardUserDefaults setObject:AZAColorHex(c) forKey:_pickingIncoming ? kIn : kOut];
    [self turnOn]; AZABubblesRefresh(); [self.tableView reloadData];
}
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc { [self save:vc.selectedColor]; }
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self save:vc.selectedColor]; }
@end
