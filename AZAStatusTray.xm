#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Estados arriba en Chats, en cuadritos (tipo Messenger)
//
// WhatsApp (revisado en 26.49.75) ya trae una fila de estados arriba de los
// Chats, pero la reparte desde su servidor (status_in_chats_tab_enabled) y la
// pinta con círculos. Aquí:
//   1. la encendemos y pedimos que empiece abierta;
//   2. cada círculo se cambia por la tarjeta de Novedades (la misma celda de
//      WhatsApp), chiquita y con esquinas redondeadas.
// El alto de la fila es el que WhatsApp calcula: no lo tocamos.
//
// Llave: status_tray. Se lee UNA vez al abrir: WhatsApp también, y así una
// celda nunca cambia de tipo a medio uso.
// =====================================================================

static const CGFloat kGap = 8;        // separación entre cuadritos
static const CGFloat kSide = 16;      // margen con la orilla de la pantalla
static const CGFloat kDesign = 98;    // ancho para el que se dibuja la tarjeta antes de achicarla
static const NSInteger kPog = 1;      // estilo "círculos" de WhatsApp (0 = tarjetas)

static BOOL gTray = NO;               // decidido al abrir WhatsApp
static Class gTiles, gBox;            // celda de la fila / contenedor de Chats
static ptrdiff_t gStyle = 0;          // dónde guarda la fila su estilo
static char kTray, kSeen;

#pragma mark - Seguro contra cierres

// Si WhatsApp se cierra dos veces seguidas al abrir con esto prendido, se apaga solo.
static NSString *const kBoot = @"aza_tray_boot";
static void AZABootOK(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([d integerForKey:kBoot]) [d setInteger:0 forKey:kBoot];
}
static void AZABootMark(void) {
    static BOOL done = NO;
    if (done || !NSThread.isMainThread) return;
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    done = YES;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:[d integerForKey:kBoot] + 1 forKey:kBoot];
    [d synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZABootOK(); });
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil
        queue:nil usingBlock:^(NSNotification *n) { AZABootOK(); }];
}

#pragma mark - Encender la fila

static BOOL AZAOnFlag(id self, SEL _cmd) {
    AZABootMark();
    static dispatch_once_t once;
    dispatch_once(&once, ^{ AZALog(@"🟩 estados en Chats: WhatsApp preguntó, encendido"); });
    return YES;
}
static BOOL AZAOnFlagSkip(id self, SEL _cmd, BOOL skip) { return AZAOnFlag(self, _cmd); }
static long long AZAExpanded(id self, SEL _cmd) { return 2; }     // 2 = empieza abierta

#pragma mark - ¿Es la fila de Chats?

static uint8_t *AZAStyle(UIView *tiles) {
    return gStyle ? (uint8_t *)(__bridge void *)tiles + gStyle : NULL;
}
static UICollectionView *AZACollection(UIView *tiles) {
    Ivar v = class_getInstanceVariable(object_getClass(tiles), "collectionView");
    id cv = v ? object_getIvar(tiles, v) : nil;
    return [cv isKindOfClass:UICollectionView.class] ? cv : nil;
}

static void AZALook(UICollectionView *cv) {      // diagnóstico, una sola vez
    __weak UICollectionView *w = cv;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UICollectionView *c = w;
        if (!c) return;
        UICollectionViewCell *one = c.visibleCells.firstObject;
        AZALog(@"🟩 estados en Chats: fila %.0fx%.0f, en pantalla=%d, visibles=%lu, cuadrito %.0fx%.0f (%@), datos %@",
               c.bounds.size.width, c.bounds.size.height, c.window != nil, (unsigned long)c.visibleCells.count,
               one.bounds.size.width, one.bounds.size.height, NSStringFromClass(one.class), NSStringFromClass([(id)c.dataSource class]));
    });
}

// La respuesta no cambia en la vida de la celda (WhatsApp no tolera mezclar tipos)
static BOOL AZAIsTray(UIView *tiles) {
    NSNumber *known = objc_getAssociatedObject(tiles, &kTray);
    if (known) return known.boolValue;
    BOOL yes = NO;
    for (UIView *v = tiles.superview; v && !yes; v = v.superview) yes = [v isKindOfClass:gBox];
    if (!yes && !tiles.window) {
        uint8_t *st = AZAStyle(tiles);
        if (!st || *st != kPog) return NO;       // todavía no se sabe
        yes = YES;
    }
    objc_setAssociatedObject(tiles, &kTray, @(yes), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (yes) {
        UICollectionView *cv = AZACollection(tiles);
        if (cv) AZALook(cv);
    }
    return yes;
}
static UIView *AZATilesOf(UIView *v) {
    while (v && ![v isKindOfClass:gTiles]) v = v.superview;
    return v;
}
static UICollectionView *AZATrayView(UICollectionViewLayout *l) {
    UICollectionView *cv = l.collectionView;
    UIView *tiles = cv ? AZATilesOf(cv) : nil;
    return tiles && AZAIsTray(tiles) ? cv : nil;
}

#pragma mark - Tarjeta en vez de círculo

static id AZACard(UIView *tiles, id (^orig)(void)) {
    uint8_t *st = tiles && AZAIsTray(tiles) ? AZAStyle(tiles) : NULL;
    if (!st || *st != kPog) return orig();
    *st = 0;
    id cell = orig();
    *st = kPog;
    if (cell) objc_setAssociatedObject(cell, &kTray, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cell;
}

static id (*oCellAt)(id, SEL, UICollectionView *, NSIndexPath *) = NULL;
static id AZACellAt(UIView *self, SEL _cmd, UICollectionView *cv, NSIndexPath *ip) {
    return AZACard(self, ^id{ return oCellAt(self, _cmd, cv, ip); });
}

// Algunas cuentas usan una fuente de datos aparte: pasa por el mismo cambio
static void AZAHookSource(UICollectionView *cv) {
    id src = cv.dataSource;
    if (!src || [src isKindOfClass:gTiles]) return;
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    SEL sel = @selector(collectionView:cellForItemAtIndexPath:);
    Method m = class_getInstanceMethod(object_getClass(src), sel);
    NSValue *key = m ? [NSValue valueWithPointer:m] : nil;
    if (!key || [done containsObject:key]) return;
    [done addObject:key];
    id (*orig)(id, SEL, UICollectionView *, NSIndexPath *) = (id (*)(id, SEL, UICollectionView *, NSIndexPath *))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id me, UICollectionView *c, NSIndexPath *ip) {
        return AZACard(AZATilesOf(c), ^id{ return orig(me, sel, c, ip); });
    }));
    AZALog(@"🟩 estados en Chats: fuente de datos %@", NSStringFromClass(object_getClass(src)));
}

// La tarjeta se arma a tamaño normal y se achica completa: foto, nombre y borde a escala
static void (*oCardLayout)(id, SEL) = NULL;
static void AZACardLayout(UICollectionViewCell *self, SEL _cmd) {
    oCardLayout(self, _cmd);
    if (!objc_getAssociatedObject(self, &kTray)) return;
    CGSize b = self.bounds.size;
    if (b.width < 20 || b.height < 20) return;
    UIView *c = self.contentView;
    CGFloat s = MIN(1, MAX(0.65, b.width / kDesign));
    CGAffineTransform t = CGAffineTransformMakeScale(s, s);
    if (!CGAffineTransformEqualToTransform(c.transform, t)) c.transform = t;
    CGSize want = CGSizeMake(b.width / s, b.height / s);
    if (fabs(c.bounds.size.width - want.width) > 0.5 || fabs(c.bounds.size.height - want.height) > 0.5)
        c.bounds = (CGRect){CGPointZero, want};
    CGPoint mid = CGPointMake(b.width / 2, b.height / 2);
    if (fabs(c.center.x - mid.x) > 0.5 || fabs(c.center.y - mid.y) > 0.5) c.center = mid;
}

#pragma mark - Acomodo

typedef struct { CGFloat x, w, h; NSInteger count; } AZARow;

static CGSize (*oContent)(id, SEL) = NULL;
static AZARow AZAMeasure(UICollectionViewLayout *l, UICollectionView *cv) {
    AZARow r = {0, 0, 0, 0};
    for (NSInteger i = 0; i < cv.numberOfSections; i++) r.count += [cv numberOfItemsInSection:i];
    UIEdgeInsets in = cv.adjustedContentInset;
    CGFloat h = oContent(l, @selector(collectionViewContentSize)).height;
    CGFloat room = cv.bounds.size.height - in.top - in.bottom;
    if (h < 1) h = room;
    else if (room > 1) h = MIN(h, room);
    if (!r.count || h < 48) return r;                       // muy bajita: dejar lo de WhatsApp
    UIView *tiles = AZATilesOf(cv);
    CGFloat off = tiles ? [cv.superview convertPoint:cv.frame.origin toView:tiles].x : 0;
    r.x = MAX(0, kSide - in.left - MAX(0, off));
    r.h = h;
    r.w = MIN(84, MAX(60, round(h * 0.84)));
    return r;
}
static CGRect AZAFrameAt(AZARow r, NSInteger i) {
    return CGRectMake(r.x + i * (r.w + kGap), 0, r.w, r.h);
}

static void (*oPrepare)(id, SEL) = NULL;
static void AZAPrepare(UICollectionViewLayout *self, SEL _cmd) {
    oPrepare(self, _cmd);
    UICollectionView *cv = AZATrayView(self);
    if (cv) AZAHookSource(cv);
}

static CGSize AZAContent(UICollectionViewLayout *self, SEL _cmd) {
    CGSize s = oContent(self, _cmd);
    UICollectionView *cv = AZATrayView(self);
    AZARow r = cv ? AZAMeasure(self, cv) : (AZARow){0, 0, 0, 0};
    if (r.w < 1) return s;
    CGFloat tail = MAX(0, kSide - cv.adjustedContentInset.right);
    return CGSizeMake(CGRectGetMaxX(AZAFrameAt(r, r.count - 1)) + tail, s.height);
}

static NSArray *(*oInRect)(id, SEL, CGRect) = NULL;
static NSArray *AZAInRect(UICollectionViewLayout *self, SEL _cmd, CGRect rect) {
    UICollectionView *cv = AZATrayView(self);
    AZARow r = cv ? AZAMeasure(self, cv) : (AZARow){0, 0, 0, 0};
    if (r.w < 1) return oInRect(self, _cmd, rect);
    NSMutableArray *out = [NSMutableArray array];
    NSInteger n = 0;
    for (NSInteger s = 0; s < cv.numberOfSections; s++)
        for (NSInteger i = 0; i < [cv numberOfItemsInSection:s]; i++, n++) {
            CGRect f = AZAFrameAt(r, n);
            if (!CGRectIntersectsRect(f, rect)) continue;
            UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes
                layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:i inSection:s]];
            a.frame = f;
            [out addObject:a];
        }
    if (!objc_getAssociatedObject(cv, &kSeen)) {
        objc_setAssociatedObject(cv, &kSeen, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AZALog(@"🟩 estados en Chats: %ld estados, cuadrito %.0fx%.0f", (long)r.count, r.w, r.h);
    }
    return out;
}

static UICollectionViewLayoutAttributes *(*oAtPath)(id, SEL, NSIndexPath *) = NULL;
static UICollectionViewLayoutAttributes *AZAAtPath(UICollectionViewLayout *self, SEL _cmd, NSIndexPath *ip) {
    UICollectionView *cv = AZATrayView(self);
    AZARow r = cv ? AZAMeasure(self, cv) : (AZARow){0, 0, 0, 0};
    if (r.w < 1) return oAtPath(self, _cmd, ip);
    NSInteger n = ip.item;
    for (NSInteger s = 0; s < ip.section && s < cv.numberOfSections; s++) n += [cv numberOfItemsInSection:s];
    UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:ip];
    a.frame = AZAFrameAt(r, n);
    return a;
}

#pragma mark - Instalar

static BOOL AZAOwn(Class c, SEL s) {            // método propio, no heredado de UIKit
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    return m && m != class_getInstanceMethod(class_getSuperclass(c), s);
}
static IMP AZAPut(Class c, SEL s, IMP repl) {
    return method_setImplementation(class_getInstanceMethod(c, s), repl);
}
static BOOL AZAForce(Class c, NSString *name, const char *types, IMP repl) {
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(name)) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", types)) return NO;
    method_setImplementation(m, repl);
    return YES;
}

static BOOL AZACards(void) {
    Class lay = objc_getClass("_TtC18WAUpdatesTabStatus40WAUpdatesStatusTilesCollectionViewLayout");
    Class card = objc_getClass("_TtC18WAUpdatesTabStatus23WAUpdatesStatusTileCell");
    gTiles = objc_getClass("_TtC18WAUpdatesTabStatus24WAUpdatesStatusTilesCell");
    gBox   = objc_getClass("_TtC28WAChatListStatusHeaderPlugin24StatusTilesContainerView");
    if (!lay || !card || !gTiles || !gBox) return NO;
    // model = { lista (8 bytes), estilo (1 byte) }; lo que sigue empieza a los 16
    Ivar model = class_getInstanceVariable(gTiles, "model"), next = class_getInstanceVariable(gTiles, "delegate");
    if (!model || !next || ivar_getOffset(next) - ivar_getOffset(model) != 16) return NO;
    SEL cellAt = @selector(collectionView:cellForItemAtIndexPath:);
    SEL ls[] = {@selector(prepareLayout), @selector(collectionViewContentSize),
                @selector(layoutAttributesForElementsInRect:), @selector(layoutAttributesForItemAtIndexPath:)};
    if (!AZAOwn(gTiles, cellAt) || !AZAOwn(card, @selector(layoutSubviews))) return NO;
    for (int i = 0; i < 4; i++) if (!AZAOwn(lay, ls[i])) return NO;

    gStyle = ivar_getOffset(model) + 8;
    oCellAt     = (id (*)(id, SEL, UICollectionView *, NSIndexPath *))AZAPut(gTiles, cellAt, (IMP)AZACellAt);
    oCardLayout = (void (*)(id, SEL))AZAPut(card, @selector(layoutSubviews), (IMP)AZACardLayout);
    oContent    = (CGSize (*)(id, SEL))AZAPut(lay, ls[1], (IMP)AZAContent);
    oPrepare    = (void (*)(id, SEL))AZAPut(lay, ls[0], (IMP)AZAPrepare);
    oInRect     = (NSArray *(*)(id, SEL, CGRect))AZAPut(lay, ls[2], (IMP)AZAInRect);
    oAtPath     = (UICollectionViewLayoutAttributes *(*)(id, SEL, NSIndexPath *))AZAPut(lay, ls[3], (IMP)AZAAtPath);
    return YES;
}

%ctor {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    // Hasta ahora esta opción no hacía nada y a algunos se les prendió sola:
    // empieza apagada para que cada quien la elija.
    if (![d boolForKey:@"aza_tray_v2"]) {
        [d setBool:YES forKey:@"aza_tray_v2"];
        [d removeObjectForKey:@"status_tray"];
    }
    if (![d boolForKey:@"status_tray"]) return;
    if ([d integerForKey:kBoot] >= 2) {
        [d removeObjectForKey:kBoot];
        [d setBool:NO forKey:@"status_tray"];
        AZALog(@"🟩 estados en Chats: WhatsApp se cerró dos veces al abrir; opción apagada");
        return;
    }

    Class props = objc_getClass("WAABProperties"), ctx = objc_getClass("WAContext");
    gTray = AZAForce(props, @"status_in_chats_tab_enabled", "B16@0:8", (IMP)AZAOnFlag);
    if (!gTray) { AZALog(@"🟩 estados en Chats: no compatible con esta versión"); return; }
    BOOL skip = AZAForce(props, @"status_in_chats_tab_enabledWithSkipExposure:", "B20@0:8B16", (IMP)AZAOnFlagSkip);
    BOOL tab  = AZAForce(ctx, @"isStatusInChatsTabEnabled", "B16@0:8", (IMP)AZAOnFlag);
    BOOL open = AZAForce(props, @"status_in_chats_tab_initial_collapse_mode", "q16@0:8", (IMP)AZAExpanded);
    BOOL cards = AZACards();
    AZALog(@"🟩 estados en Chats: listo (%d%d%d), cuadritos=%d", skip, tab, open, cards);
}
