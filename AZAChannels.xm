#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Canales apilados en Novedades (channels_stack)
// (revisado en WhatsApp 26.49.75)
//
// Doblados se ve el primer canal como una tarjeta con las demás asomadas debajo.
// A WhatsApp no se le quita ninguna fila (sus actualizaciones cuentan filas y se
// cerraría): solo se le dice a la tabla cuánto mide cada una. La fila 2 y la 3 son
// los dos bordes que asoman, y el resto mide cero.
//   WAUpdatesTableManagerImpl   delegado de la tabla (no define alto de fila)
//   WAUpdatesNewsletterCell     canales que sigues; los sugeridos usan otra celda
//   UpdatesTitleHeaderView      título "Canales"; ahí va el botón
// =====================================================================

static NSString *const kOpen = @"aza_channels_open";
static const CGFloat kEdge1 = 9, kEdge2 = 8;
static char kSection, kFirst, kCount, kButton, kDeco, kState, kOpacity, kClip;
static Class gCell, gHeader;
static NSHashTable *gTables;

static BOOL AZAStackOn(void) { return AZAPrefOn(@"channels_stack"); }
static BOOL AZAFolded(UITableView *t) {
    return AZAStackOn() && !t.isEditing && [objc_getAssociatedObject(t, &kCount) integerValue] > 1
        && ![NSUserDefaults.standardUserDefaults boolForKey:kOpen];
}
// Posición dentro de los canales doblados; -1 = fila normal
static NSInteger AZASpot(UITableView *t, NSIndexPath *ip) {
    NSNumber *s = objc_getAssociatedObject(t, &kSection);
    if (!ip || !s || s.integerValue != ip.section || !AZAFolded(t)) return -1;
    return MAX(-1, ip.row - [objc_getAssociatedObject(t, &kFirst) integerValue]);
}
static void AZARemeasure(UITableView *t, BOOL animated) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!t.window) return;
        void (^go)(void) = ^{ [t beginUpdates]; [t endUpdates]; };
        if (animated) go(); else [UIView performWithoutAnimation:go];
        [t setNeedsLayout];
    });
}

#pragma mark - Dibujo

static UIColor *AZATint(CGFloat dark, CGFloat light) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:dark] : [UIColor colorWithWhite:0 alpha:light];
    }];
}
@interface AZACardView : UIView
@property (nonatomic) CGFloat radius, side, above;      // above: cuánto sigue hacia arriba, tapado por la tarjeta de delante
@end
@implementation AZACardView { UIView *_body; }
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    _body = [UIView new];
    _body.layer.borderWidth = 1;
    _body.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:_body];
    return self;
}
- (void)setFill:(CGFloat)a { _body.backgroundColor = AZATint(a, a * 0.7); [self tintEdge]; }
- (void)tintEdge { _body.layer.borderColor = [AZATint(0.17, 0.12) resolvedColorWithTraitCollection:self.traitCollection].CGColor; }
- (void)traitCollectionDidChange:(UITraitCollection *)p { [super traitCollectionDidChange:p]; [self tintEdge]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    _body.layer.cornerRadius = self.radius;
    _body.frame = CGRectMake(self.side, -self.above, s.width - 2 * self.side, s.height + self.above);
}
@end

static void AZADim(UIView *v, BOOL hide) {          // esconder sin perder la opacidad que tenía
    NSNumber *was = objc_getAssociatedObject(v, &kOpacity);
    if (hide && !was) { objc_setAssociatedObject(v, &kOpacity, @(v.layer.opacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.layer.opacity = 0; }
    else if (hide && v.layer.opacity != 0) v.layer.opacity = 0;
    else if (!hide && was) { v.layer.opacity = was.floatValue; objc_setAssociatedObject(v, &kOpacity, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
}
static void AZALines(UIView *v, BOOL hide, int depth) {      // la rayita de separación
    for (UIView *s in v.subviews) {
        if ((s.bounds.size.height <= 1.01 && s.bounds.size.height > 0 && s.bounds.size.width > 100) || objc_getAssociatedObject(s, &kOpacity)) AZADim(s, hide);
        else if (depth > 0) AZALines(s, hide, depth - 1);
    }
}
static void AZADress(UITableViewCell *cell, NSInteger spot) {
    NSInteger want = spot < 0 ? 0 : MIN(spot, 3) + 1;        // 0 normal, 1 tarjeta, 2 y 3 bordes, 4 oculta
    NSInteger now = [objc_getAssociatedObject(cell, &kState) integerValue];
    AZACardView *deco = objc_getAssociatedObject(cell, &kDeco);
    if (want == 0 && now == 0) return;
    if (want != now) {
        // Volver a como estaba antes de vestirla de nuevo
        for (UIView *s in cell.subviews) AZADim(s, NO);
        AZALines(cell, NO, 3);
        NSNumber *clip = objc_getAssociatedObject(cell, &kClip);
        if (clip) { cell.clipsToBounds = clip.boolValue; objc_setAssociatedObject(cell, &kClip, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        [deco removeFromSuperview]; deco = nil;
        objc_setAssociatedObject(cell, &kDeco, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &kState, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (want == 0) return;
        if (want < 4) {
            deco = [AZACardView new];
            deco.radius = want == 1 ? 20 : 17;
            deco.side = want == 1 ? 8 : want == 2 ? 20 : 33;
            deco.above = want == 1 ? 0 : 44;
            [deco setFill:want == 1 ? 0.065 : want == 2 ? 0.05 : 0.03];
            objc_setAssociatedObject(cell, &kDeco, deco, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (want > 1) {
            objc_setAssociatedObject(cell, &kClip, @(cell.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            cell.clipsToBounds = YES;
        }
    }
    if (deco) {
        if (deco.superview != cell || cell.subviews.lastObject != deco) [cell addSubview:deco];
        if (!CGRectEqualToRect(deco.frame, cell.bounds)) { deco.frame = cell.bounds; [deco setNeedsLayout]; }
    }
    if (want == 1) AZALines(cell, YES, 3);
    else for (UIView *s in cell.subviews) if (s != deco) AZADim(s, YES);
}

#pragma mark - Botón

static void AZAFlip(UITableView *t) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setBool:![d boolForKey:kOpen] forKey:kOpen];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    AZARemeasure(t, YES);
}
@interface AZAStackButton : UIButton
@property (nonatomic, weak) UITableView *table;
@end
@implementation AZAStackButton
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.backgroundColor = AZATint(0.11, 0.06);
    self.layer.cornerRadius = 15;
    self.layer.borderWidth = 1;
    self.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [self setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    self.tintColor = UIColor.labelColor;
    self.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;      // la flecha, después del número
    [self addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)tap { if (self.table) AZAFlip(self.table); }
- (void)showOpen:(BOOL)open count:(NSInteger)n {
    NSString *key = [NSString stringWithFormat:@"%d-%ld", open, (long)n];
    if ([key isEqual:self.accessibilityIdentifier]) return;
    self.accessibilityIdentifier = key;
    [self setTitle:[NSString stringWithFormat:@"%ld  ", (long)n] forState:UIControlStateNormal];
    [self setImage:[UIImage systemImageNamed:open ? @"chevron.up" : @"chevron.down" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    self.accessibilityLabel = open ? [AZATheme t:@"Apilar canales" en:@"Stack channels"] : [AZATheme t:@"Desplegar canales" en:@"Expand channels"];
    self.layer.borderColor = [AZATint(0.2, 0.12) resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
@end

static UIView *AZAPiece(id o, const char *name) {
    Ivar v = class_getInstanceVariable(object_getClass(o), name);
    id x = v ? object_getIvar(o, v) : nil;
    return [x isKindOfClass:UIView.class] ? x : nil;
}
static void AZAPlaceButton(UITableView *t, NSInteger section) {
    AZAStackButton *b = objc_getAssociatedObject(t, &kButton);
    NSInteger n = [objc_getAssociatedObject(t, &kCount) integerValue];
    if (!AZAStackOn() || section < 0 || n < 2 || t.isEditing) { [b removeFromSuperview]; return; }
    UIView *head = nil;                                       // el título más cercano hacia arriba
    for (NSInteger k = section; k >= MAX(0, section - 2) && !head; k--) {
        UIView *h = [t headerViewForSection:k];
        if ([h isKindOfClass:gHeader]) head = h;
    }
    if (!head) { [b removeFromSuperview]; return; }           // título fuera de la pantalla
    UIView *title = AZAPiece(head, "titleLabel");
    if (!title) return;
    if (!b) {
        b = [AZAStackButton new];
        b.table = t;
        objc_setAssociatedObject(t, &kButton, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AZALog(@"📚 canales apilados: botón puesto (%ld canales)", (long)n);
    }
    [b showOpen:[NSUserDefaults.standardUserDefaults boolForKey:kOpen] count:n];
    if (b.superview != head || head.subviews.lastObject != b) [head addSubview:b];
    CGFloat right = head.bounds.size.width - 20 - head.safeAreaInsets.right;
    for (NSString *s in @[@"primaryActionButton", @"secondaryActionButton", @"extraActionButton"]) {
        UIView *o = AZAPiece(head, s.UTF8String);             // si WhatsApp pone sus botones, a la izquierda de ellos
        if (o && !o.hidden && o.alpha > 0.05 && o.bounds.size.width > 1 && [o isDescendantOfView:head])
            right = MIN(right, CGRectGetMinX([o convertRect:o.bounds toView:head]) - 10);
    }
    CGFloat w = ceil([b sizeThatFits:CGSizeMake(200, 30)].width) + 26, y = CGRectGetMidY([title convertRect:title.bounds toView:head]) - 15;
    CGRect f = CGRectMake(round(right - w), round(y), w, 30);
    if (!CGRectEqualToRect(b.frame, f)) b.frame = f;
}

#pragma mark - Repaso en cada acomodo de la pantalla

static void AZAPass(UITableView *t) {
    if (!t.window) return;
    BOOL on = AZAStackOn();
    if (!on && !objc_getAssociatedObject(t, &kSection)) return;
    [gTables addObject:t];
    NSArray<UITableViewCell *> *cells = t.visibleCells;
    NSNumber *old = objc_getAssociatedObject(t, &kSection);
    NSInteger found = -1; BOOL wrong = NO;
    for (UITableViewCell *c in cells) {
        NSIndexPath *ip = [t indexPathForCell:c];
        if (!ip) continue;
        if ([c isKindOfClass:gCell]) found = found < 0 ? ip.section : MIN(found, ip.section);
        else if (old && ip.section == old.integerValue) wrong = YES;      // las secciones se movieron
    }
    if (found >= 0 || wrong) {
        // Si antes del primer canal hay otra fila en la sección (los filtros), esa no se dobla
        NSInteger first = [objc_getAssociatedObject(t, &kFirst) integerValue], low = NSNotFound; BOOL sure = NO;
        for (UITableViewCell *c in cells) { NSIndexPath *ip = [t indexPathForCell:c]; if (ip && ip.section == found && [c isKindOfClass:gCell]) low = MIN(low, ip.row); }
        if (low == 0) sure = YES;
        else if (low != NSNotFound) for (UITableViewCell *c in cells) { NSIndexPath *ip = [t indexPathForCell:c]; if (ip && ip.section == found && ip.row == low - 1) sure = YES; }
        if (sure) first = low; else if (found < 0) first = 0;
        BOOL shifted = [objc_getAssociatedObject(t, &kFirst) integerValue] != first;
        objc_setAssociatedObject(t, &kFirst, @(first), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSInteger n = found >= 0 ? [t numberOfRowsInSection:found] - first : 0, had = [objc_getAssociatedObject(t, &kCount) integerValue];
        BOOL moved = shifted || !old || old.integerValue != found || (had > 1) != (n > 1);
        objc_setAssociatedObject(t, &kSection, found >= 0 ? @(found) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(t, &kCount, @(n), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (moved && on && ![NSUserDefaults.standardUserDefaults boolForKey:kOpen]) AZARemeasure(t, NO);
    }
    for (UITableViewCell *c in cells) AZADress(c, AZASpot(t, [t indexPathForCell:c]));
    NSNumber *s = objc_getAssociatedObject(t, &kSection);
    AZAPlaceButton(t, s ? s.integerValue : -1);
}

static void (*oLayout)(id, SEL);
static void nLayout(UIViewController *self, SEL _cmd) {
    oLayout(self, _cmd);
    UITableView *t = [self respondsToSelector:@selector(tableView)] ? [(UITableViewController *)self tableView] : nil;
    if ([t isKindOfClass:UITableView.class]) AZAPass(t);
}
static void (*oSelect)(id, SEL, id, id);
static void nSelect(id self, SEL _cmd, UITableView *t, NSIndexPath *ip) {
    if (AZASpot(t, ip) > 0) { [t deselectRowAtIndexPath:ip animated:NO]; AZAFlip(t); return; }      // tocar los bordes también despliega
    oSelect(self, _cmd, t, ip);
}
static CGFloat nHeight(id self, SEL _cmd, UITableView *t, NSIndexPath *ip) {
    NSInteger k = AZASpot(t, ip);
    return k <= 0 ? t.rowHeight : k == 1 ? kEdge1 : k == 2 ? kEdge2 : 0;
}

static IMP AZAPut(Class c, SEL sel, IMP repl) {
    Method m = class_getInstanceMethod(c, sel);
    return m ? method_setImplementation(m, repl) : NULL;
}
%ctor {
    Class man = objc_getClass("_TtC12WAUpdatesTab25WAUpdatesTableManagerImpl"), vc = objc_getClass("WAUpdatesTabViewController");
    gCell = objc_getClass("_TtC22WAUpdatesTabNewsletter23WAUpdatesNewsletterCell");
    gHeader = objc_getClass("_TtC14WAUpdatesTabUI22UpdatesTitleHeaderView");
    SEL lay = @selector(viewDidLayoutSubviews), sel = @selector(tableView:didSelectRowAtIndexPath:), hei = @selector(tableView:heightForRowAtIndexPath:);
    // Todo o nada
    BOOL ok = man && vc && gCell && gHeader && class_getInstanceMethod(man, sel) && !class_getInstanceMethod(man, hei)
        && class_getInstanceVariable(gHeader, "titleLabel")
        && class_getInstanceMethod(vc, lay) != class_getInstanceMethod(class_getSuperclass(vc), lay);
    ok = ok && class_addMethod(man, hei, (IMP)nHeight, "d32@0:8@16@24");
    AZALog(@"🧩 canales apilados: %@", ok ? @"listo" : @"no compatible con esta versión");
    if (!ok) return;
    gTables = [NSHashTable weakObjectsHashTable];
    oLayout = (void (*)(id, SEL))AZAPut(vc, lay, (IMP)nLayout);
    oSelect = (void (*)(id, SEL, id, id))AZAPut(man, sel, (IMP)nSelect);
    [NSNotificationCenter.defaultCenter addObserverForName:kAZAPrefChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (![n.object isEqual:@"channels_stack"]) return;
        if (AZAStackOn()) [NSUserDefaults.standardUserDefaults setBool:NO forKey:kOpen];
        for (UITableView *t in gTables.allObjects) AZARemeasure(t, NO);
    }];
}
