#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Novedades en cuadrícula (estilo historias de Messenger)
//
// WhatsApp (revisado en 26.49.75) pinta los estados de la pestaña Novedades
// con WAUpdatesStatusTilesCell: UNA fila de tarjetas que se desliza de lado.
// Aquí usamos sus mismas tarjetas, pero acomodadas de tres en tres hacia abajo:
//   - layout de la colección -> nuestras posiciones
//   - alto de la celda       -> todas las filas (la tabla es la que se desliza)
// Solo en la pestaña Novedades. Llave: status_grid.
// =====================================================================

static const CGFloat kGap = 8;        // separación entre tarjetas
static const CGFloat kRatio = 1.6;    // alto / ancho
static const CGFloat kSide = 16;      // margen a cada lado de la pantalla

static char kIsUpdates, kGridOn, kKey, kTries, kNative, kWanted;
static BOOL gInOrig = NO;             // dentro del código de WhatsApp que mide la celda
static NSHashTable *gCells = nil;

#pragma mark - Medidas

typedef struct { CGFloat w, h, total, x; NSInteger cols, count; } AZAGrid;

static AZAGrid AZAMeasure(UICollectionView *cv, CGFloat widthHint) {
    AZAGrid g = {0, 0, 0, 0, 3, 0};
    UIEdgeInsets in = cv.adjustedContentInset;
    CGFloat full = widthHint > 1 ? widthHint : cv.bounds.size.width;
    // Completar el margen que no traigan ya la celda o la colección
    UIView *cell = cv;
    while (cell && ![cell isKindOfClass:UITableViewCell.class]) cell = cell.superview;
    CGFloat off = cell && widthHint <= 1 ? [cv.superview convertPoint:cv.frame.origin toView:cell].x : 0;
    g.x = MAX(0, kSide - in.left - MAX(0, off));
    CGFloat W = full - in.left - in.right - 2 * g.x;
    if (W < 150) return g;
    g.cols = W > 600 ? 5 : 3;                               // iPad / horizontal
    CGFloat s = UIScreen.mainScreen.scale ?: 2;
    g.w = floor((W - kGap * (g.cols - 1)) / g.cols * s) / s;
    g.h = round(g.w * kRatio);
    for (NSInteger i = 0; i < cv.numberOfSections; i++) g.count += [cv numberOfItemsInSection:i];
    NSInteger rows = (g.count + g.cols - 1) / g.cols;
    g.total = rows ? rows * (g.h + kGap) - kGap : 0;
    return g;
}
static CGRect AZAFrameAt(AZAGrid g, NSInteger i) {
    return CGRectMake(g.x + (i % g.cols) * (g.w + kGap), (i / g.cols) * (g.h + kGap), g.w, g.h);
}

#pragma mark - Alto de la celda

// Solo la restricción de alto de esta celda usa esta clase. WhatsApp sigue
// leyendo y escribiendo "su" alto; el que cuenta de verdad es el de la cuadrícula.
@interface AZAGridHeight : NSLayoutConstraint
@end
@implementation AZAGridHeight
- (void)setConstant:(CGFloat)c {
    NSNumber *want = objc_getAssociatedObject(self, &kWanted);
    if (gInOrig && want) {
        objc_setAssociatedObject(self, &kNative, @(c), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [super setConstant:want.doubleValue];
    } else [super setConstant:c];
}
- (CGFloat)constant {
    NSNumber *native = gInOrig ? objc_getAssociatedObject(self, &kNative) : nil;
    return native ? native.doubleValue : [super constant];
}
@end

static id AZAIvar(id o, const char *name) {
    Ivar v = class_getInstanceVariable(object_getClass(o), name);
    return v ? object_getIvar(o, v) : nil;
}
static UICollectionView *AZACollection(id cell) {
    id cv = AZAIvar(cell, "collectionView");
    return [cv isKindOfClass:UICollectionView.class] ? cv : nil;
}
static NSLayoutConstraint *AZAHeight(id cell) {
    id c = AZAIvar(cell, "heightConstraint");
    return [c isKindOfClass:NSLayoutConstraint.class] ? c : nil;
}
static void AZASetHeight(id cell, CGFloat h) {
    NSLayoutConstraint *c = AZAHeight(cell);
    if (!c || h < 1) return;
    if (![c isKindOfClass:AZAGridHeight.class]) {
        if (object_getClass(c) != NSLayoutConstraint.class) return;
        objc_setAssociatedObject(c, &kNative, @(c.constant), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        object_setClass(c, AZAGridHeight.class);
    }
    objc_setAssociatedObject(c, &kWanted, @(h), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL was = gInOrig; gInOrig = NO;
    if (fabs(c.constant - h) > 0.5) c.constant = h;
    gInOrig = was;
}
static void AZARestoreHeight(id cell) {
    NSLayoutConstraint *c = AZAHeight(cell);
    if (![c isKindOfClass:AZAGridHeight.class]) return;
    NSNumber *native = objc_getAssociatedObject(c, &kNative);
    objc_setAssociatedObject(c, &kWanted, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(c, &kNative, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (native) c.constant = native.doubleValue;
    object_setClass(c, NSLayoutConstraint.class);
}

#pragma mark - ¿Toca cuadrícula?

static BOOL AZAGridFor(UIView *cell) {
    if (!AZAPrefOn(@"status_grid")) return NO;
    NSNumber *known = objc_getAssociatedObject(cell, &kIsUpdates);
    if (known) return known.boolValue;
    if (cell.window) {
        Class tab = objc_getClass("WAUpdatesTabViewController");
        BOOL yes = NO;
        for (UIResponder *r = cell; r && !yes; r = r.nextResponder) yes = tab && [r isKindOfClass:tab];
        objc_setAssociatedObject(cell, &kIsUpdates, @(yes), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AZALog(@"🔲 cuadrícula: celda de estados en %@", yes ? @"Novedades" : @"otra pantalla (no se toca)");
        return yes;
    }
    // Aún fuera de pantalla: solo Novedades usa esta celda, salvo con la fila arriba del buscador
    return !(AZAPrefOn(@"status_tray") && AZAPrefOn(@"status_tray_top"));
}

static void AZARefreshTable(UIView *cell) {
    UIView *t = cell.superview;
    while (t && ![t isKindOfClass:UITableView.class]) t = t.superview;
    if (!t) return;
    __weak UITableView *table = (UITableView *)t;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!table.window) return;
        [UIView performWithoutAnimation:^{ [table beginUpdates]; [table endUpdates]; }];
    });
}

// Lo que la colección baja dentro de la celda: sin sumarlo, la última fila sale cortada
static CGFloat AZAOffset(UIView *cell, UICollectionView *cv) {
    return MIN(40, MAX(0, [cv.superview convertPoint:cv.frame.origin toView:cell].y));
}

static void AZAApply(UIView *cell, BOOL grid) {
    UICollectionView *cv = AZACollection(cell);
    if (!cv) return;
    BOOL was = [objc_getAssociatedObject(cv, &kGridOn) boolValue];
    if (!grid) {
        if (!was) return;
        objc_setAssociatedObject(cv, &kGridOn, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cv, &kKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        cv.scrollEnabled = YES;
        AZARestoreHeight(cell);
        [cv.collectionViewLayout invalidateLayout];
        AZARefreshTable(cell);
        return;
    }
    AZAGrid g = AZAMeasure(cv, 0);
    if (!g.count) return;                                   // todavía sin datos
    if (!was) objc_setAssociatedObject(cv, &kGridOn, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (cv.scrollEnabled) cv.scrollEnabled = NO;            // la que se desliza es la pantalla

    UIEdgeInsets in = cv.adjustedContentInset;
    CGFloat need = g.total + in.top + in.bottom;
    NSString *key = [NSString stringWithFormat:@"%.1f/%.1f/%ld/%ld", g.w, g.h, (long)g.cols, (long)g.count];
    if (![key isEqual:objc_getAssociatedObject(cv, &kKey)]) {
        objc_setAssociatedObject(cv, &kKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(cell, &kTries, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cv.collectionViewLayout invalidateLayout];
        AZALog(@"🔲 cuadrícula: %ld estados, tarjeta %.0fx%.0f, alto %.0f", (long)g.count, g.w, g.h, need);
    }
    AZASetHeight(cell, need);
    CGPoint start = CGPointMake(-in.left, -in.top);
    if (!CGPointEqualToPoint(cv.contentOffset, start)) cv.contentOffset = start;

    // Avisar a la tabla que la fila creció (pocos intentos, para no ciclar)
    NSInteger tries = [objc_getAssociatedObject(cell, &kTries) integerValue];
    if (cell.window && (fabs(cv.bounds.size.height - need) > 1 || cell.bounds.size.height + 1 < need + AZAOffset(cell, cv)) && tries < 3) {
        objc_setAssociatedObject(cell, &kTries, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AZARefreshTable(cell);
    }
}

#pragma mark - Celda

static void (*oCellLayout)(id, SEL) = NULL;
static void AZACellLayout(UIView *self, SEL _cmd) {
    if (!gCells) gCells = [NSHashTable weakObjectsHashTable];
    [gCells addObject:self];
    BOOL grid = AZAGridFor(self);
    BOOL was = gInOrig;
    gInOrig = grid;
    oCellLayout(self, _cmd);
    gInOrig = was;
    AZAApply(self, grid);
}

static CGSize (*oCellFit)(id, SEL, CGSize, float, float) = NULL;
static CGSize AZACellFit(UIView *self, SEL _cmd, CGSize target, float hp, float vp) {
    UICollectionView *cv = AZAGridFor(self) ? AZACollection(self) : nil;
    AZAGrid g = cv ? AZAMeasure(cv, target.width) : (AZAGrid){0, 0, 0, 0, 3, 0};
    if (!g.count) return oCellFit(self, _cmd, target, hp, vp);
    CGFloat need = g.total + cv.adjustedContentInset.top + cv.adjustedContentInset.bottom;
    AZASetHeight(self, need);
    BOOL was = gInOrig;
    gInOrig = YES;
    CGSize s = oCellFit(self, _cmd, target, hp, vp);
    gInOrig = was;
    s.height = MAX(s.height, need + AZAOffset(self, cv));
    return s;
}

#pragma mark - Layout

static UICollectionView *AZAGridView(UICollectionViewLayout *l) {
    UICollectionView *cv = l.collectionView;
    return cv && [objc_getAssociatedObject(cv, &kGridOn) boolValue] ? cv : nil;
}

static void (*oPrepare)(id, SEL) = NULL;
static void AZAPrepare(UICollectionViewLayout *self, SEL _cmd) {
    oPrepare(self, _cmd);
    UICollectionView *cv = AZAGridView(self);
    if (!cv) return;
    // Llegaron o se fueron estados: volver a medir la celda
    AZAGrid g = AZAMeasure(cv, 0);
    NSString *key = [NSString stringWithFormat:@"%.1f/%.1f/%ld/%ld", g.w, g.h, (long)g.cols, (long)g.count];
    if (!g.count || [key isEqual:objc_getAssociatedObject(cv, &kKey)]) return;
    UIView *v = cv;
    while (v && ![v isKindOfClass:UITableViewCell.class]) v = v.superview;
    __weak UIView *cell = v;
    dispatch_async(dispatch_get_main_queue(), ^{ [cell setNeedsLayout]; });
}

static CGSize (*oContent)(id, SEL) = NULL;
static CGSize AZAContent(UICollectionViewLayout *self, SEL _cmd) {
    UICollectionView *cv = AZAGridView(self);
    if (!cv) return oContent(self, _cmd);
    AZAGrid g = AZAMeasure(cv, 0);
    return CGSizeMake(2 * g.x + g.cols * (g.w + kGap) - kGap, g.total);
}

static NSArray *(*oInRect)(id, SEL, CGRect) = NULL;
static NSArray *AZAInRect(UICollectionViewLayout *self, SEL _cmd, CGRect rect) {
    UICollectionView *cv = AZAGridView(self);
    AZAGrid g = cv ? AZAMeasure(cv, 0) : (AZAGrid){0, 0, 0, 0, 3, 0};
    if (g.w < 1) return oInRect(self, _cmd, rect);
    NSMutableArray *out = [NSMutableArray array];
    NSInteger n = 0;
    for (NSInteger s = 0; s < cv.numberOfSections; s++)
        for (NSInteger i = 0; i < [cv numberOfItemsInSection:s]; i++, n++) {
            CGRect f = AZAFrameAt(g, n);
            if (!CGRectIntersectsRect(f, rect)) continue;
            UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes
                layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:i inSection:s]];
            a.frame = f;
            [out addObject:a];
        }
    return out;
}

static UICollectionViewLayoutAttributes *(*oAtPath)(id, SEL, NSIndexPath *) = NULL;
static UICollectionViewLayoutAttributes *AZAAtPath(UICollectionViewLayout *self, SEL _cmd, NSIndexPath *ip) {
    UICollectionView *cv = AZAGridView(self);
    AZAGrid g = cv ? AZAMeasure(cv, 0) : (AZAGrid){0, 0, 0, 0, 3, 0};
    if (g.w < 1) return oAtPath(self, _cmd, ip);
    NSInteger n = ip.item;
    for (NSInteger s = 0; s < ip.section && s < cv.numberOfSections; s++) n += [cv numberOfItemsInSection:s];
    UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:ip];
    a.frame = AZAFrameAt(g, n);
    return a;
}

static CGPoint (*oTarget)(id, SEL, CGPoint) = NULL;
static CGPoint AZATarget(UICollectionViewLayout *self, SEL _cmd, CGPoint p) {
    UICollectionView *cv = AZAGridView(self);
    if (!cv) return oTarget(self, _cmd, p);
    return CGPointMake(-cv.adjustedContentInset.left, -cv.adjustedContentInset.top);
}

#pragma mark - Lista vertical -> tarjetas

// WhatsApp tiene dos diseños para Novedades y los reparte desde su servidor: las tarjetas,
// o una lista vertical (modo 4) que no usa la celda de tarjetas. Con la cuadrícula
// prendida pedimos siempre tarjetas. WhatsApp lo lee una sola vez al abrirse.
static long long (*oMode)(id, SEL) = NULL;
static long long AZAMode(id self, SEL _cmd) {
    long long m = oMode(self, _cmd);
    BOOL change = m == 4 && AZAPrefOn(@"status_grid");
    AZALog(@"🔲 cuadrícula: diseño de Novedades = %lld%@", m, change ? @" (lista) -> tarjetas" : @"");
    return change ? 0 : m;
}

// Diagnóstico: qué celdas se ven de verdad en Novedades
static void (*oAppear)(id, SEL, BOOL) = NULL;
static void AZAAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    oAppear(self, _cmd, animated);
    if (!AZAPrefOn(@"status_grid")) return;
    __weak UIViewController *vc = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *v = vc.viewIfLoaded;
        UITableView *t = [v isKindOfClass:UITableView.class] ? (UITableView *)v : nil;
        for (UIView *s in v.subviews) if (!t && [s isKindOfClass:UITableView.class]) t = (UITableView *)s;
        if (!t.window) return;
        NSCountedSet *seen = [NSCountedSet set];
        for (UITableViewCell *c in t.visibleCells) [seen addObject:NSStringFromClass(c.class)];
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *n in seen) [names addObject:[NSString stringWithFormat:@"%@ x%lu", n, (unsigned long)[seen countForObject:n]]];
        static NSString *last;
        NSString *line = [names componentsJoinedByString:@", "];
        if ([line isEqualToString:last]) return;
        last = line;
        AZALog(@"🔲 Novedades muestra: %@", line);
    });
}

#pragma mark - Instalar

static IMP AZAPut(Class c, NSString *sel, IMP repl) {
    Method m = class_getInstanceMethod(c, NSSelectorFromString(sel));
    return m ? method_setImplementation(m, repl) : NULL;
}

%ctor {
    Class cell = objc_getClass("_TtC18WAUpdatesTabStatus24WAUpdatesStatusTilesCell");
    Class lay  = objc_getClass("_TtC18WAUpdatesTabStatus40WAUpdatesStatusTilesCollectionViewLayout");
    // Todo o nada: si una versión nueva de WhatsApp cambia algo, no tocamos nada
    BOOL ok = cell && lay
        && class_getInstanceVariable(cell, "collectionView") && class_getInstanceVariable(cell, "heightConstraint");
    NSArray *cs = @[@"layoutSubviews", @"systemLayoutSizeFittingSize:withHorizontalFittingPriority:verticalFittingPriority:"];
    NSArray *ls = @[@"prepareLayout", @"collectionViewContentSize", @"layoutAttributesForElementsInRect:",
                    @"layoutAttributesForItemAtIndexPath:", @"targetContentOffsetForProposedContentOffset:"];
    // Deben ser métodos propios de esas clases, no heredados de UIKit
    for (NSString *s in cs) ok = ok && class_getInstanceMethod(cell, NSSelectorFromString(s))
        != class_getInstanceMethod(UITableViewCell.class, NSSelectorFromString(s));
    for (NSString *s in ls) ok = ok && class_getInstanceMethod(lay, NSSelectorFromString(s))
        != class_getInstanceMethod(UICollectionViewLayout.class, NSSelectorFromString(s));
    AZALog(@"🧩 cuadrícula de novedades: %@", ok ? @"lista" : @"no compatible con esta versión");
    if (!ok) return;

    oCellLayout = (void (*)(id, SEL))AZAPut(cell, cs[0], (IMP)AZACellLayout);
    oCellFit    = (CGSize (*)(id, SEL, CGSize, float, float))AZAPut(cell, cs[1], (IMP)AZACellFit);
    oPrepare    = (void (*)(id, SEL))AZAPut(lay, ls[0], (IMP)AZAPrepare);
    oContent    = (CGSize (*)(id, SEL))AZAPut(lay, ls[1], (IMP)AZAContent);
    oInRect     = (NSArray *(*)(id, SEL, CGRect))AZAPut(lay, ls[2], (IMP)AZAInRect);
    oAtPath     = (UICollectionViewLayoutAttributes *(*)(id, SEL, NSIndexPath *))AZAPut(lay, ls[3], (IMP)AZAAtPath);
    oTarget     = (CGPoint (*)(id, SEL, CGPoint))AZAPut(lay, ls[4], (IMP)AZATarget);

    Class props = objc_getClass("WAABProperties"), tab = objc_getClass("WAUpdatesTabViewController");
    oMode   = (long long (*)(id, SEL))AZAPut(props, @"updates_tab_status_tiles_mode_with_newsletters", (IMP)AZAMode);
    if (class_getInstanceMethod(tab, @selector(viewDidAppear:)) != class_getInstanceMethod(class_getSuperclass(tab), @selector(viewDidAppear:)))
        oAppear = (void (*)(id, SEL, BOOL))AZAPut(tab, @"viewDidAppear:", (IMP)AZAAppear);
    AZALog(@"🧩 cuadrícula: diseño=%d, pantalla=%d", oMode != NULL, oAppear != NULL);

    [[NSNotificationCenter defaultCenter] addObserverForName:kAZAPrefChanged object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            if ([n.object isEqual:@"status_grid"]) for (UIView *c in gCells) [c setNeedsLayout];
        }];
}
