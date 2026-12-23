#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"
#import "AZAGlass.h"

// =====================================================================
// AZAWhats — Quien está en línea: marco verde y puntito en la foto, y nombre en verde (online_ring)
// Solo en la lista de chats y solo mientras se ve en pantalla. Es el mismo dato
// que WhatsApp enseña al abrir el chat, así que respeta la privacidad de cada
// quien. También el aro de vidrio de las fotos (status_ring), que no depende de eso.
// A propósito: ni avisos de "se conectó" ni historial de horas.
// (puntos revisados en WhatsApp 26.49.75)
//   isUserOnline:                      WAUserJID         -> ¿está en línea?
//   subscribeToJIDIfNeeded:groupJID:   WAUserOrGroupJID  -> pedir el dato (lo mismo al abrir un chat)
//   xmppConnection:presenceChanged:forJID:               -> llegó un cambio
// Regla de WhatsApp: solo entrega el dato a quien también aparece en línea. Con
// "Ocultar en línea" prendido la petición se queda guardada y nunca sale
// (lastSentPresence != 1), así que el contorno no puede funcionar a la vez.
// =====================================================================

@interface NSObject (AZAOnline)
- (id)userContext;
- (id)xmppConnection;
- (id)presenceController;
- (BOOL)isUserOnline:(id)userJID;
- (BOOL)isUserSubscribed:(id)userJID;
- (NSUInteger)lastSentPresence;
- (void)sendPresence;
- (void)subscribeToJIDIfNeeded:(id)jid groupJID:(id)group;
+ (id)withUserJID:(id)userJID;
- (id)chatSession;
- (id)chatJID;
- (id)asUserJID;
- (BOOL)isGroupChat;
- (BOOL)isNewsletterChat;
- (BOOL)isStatusChat;
- (BOOL)isBotChat;
@end
@interface WAChatSessionCell : UITableViewCell
@end

static const CGFloat kLine = 3.5;
static char kRing, kName, kOldColor, kGlass;
@interface AZAWeak : NSObject
@property (nonatomic, weak) UILabel *view;
@end
@implementation AZAWeak
@end
static NSHashTable *gCells;
static BOOL gAsking = NO, gPainting = NO;

static BOOL AZAOnlineOn(void) { return AZAPrefOn(@"online_ring"); }

// Solo chats de persona a persona
static id AZAPerson(WAChatSessionCell *cell) {
    id s = [cell respondsToSelector:@selector(chatSession)] ? [(id)cell chatSession] : nil;
    id jid = [s respondsToSelector:@selector(chatJID)] ? [s chatJID] : nil;
    if (![jid respondsToSelector:@selector(asUserJID)]) return nil;
    if ([jid isGroupChat] || [jid isNewsletterChat] || [jid isStatusChat] || [jid isBotChat]) return nil;
    return [jid asUserJID];
}
static id AZAPresence(WAChatSessionCell *cell) {
    id c = [cell respondsToSelector:@selector(userContext)] ? [(id)cell userContext] : nil;
    id x = [c respondsToSelector:@selector(xmppConnection)] ? [c xmppConnection] : nil;
    id p = [x respondsToSelector:@selector(presenceController)] ? [x presenceController] : nil;
    return [p respondsToSelector:@selector(isUserOnline:)] && [p respondsToSelector:@selector(subscribeToJIDIfNeeded:groupJID:)] ? p : nil;
}

static UIView *AZAFindPhoto(UIView *v) {
    for (UIView *s in v.subviews) {
        if (!s.hidden && s.bounds.size.width >= 24 && [NSStringFromClass(s.class) isEqualToString:@"WDSProfilePhotoView"]) return s;
        UIView *f = AZAFindPhoto(s);
        if (f) return f;
    }
    return nil;
}
// Ojo: el método imageViewContactPicture CREA una foto vacía si la fila es de las nuevas
// (WDSChatListItemView); por eso se leen las variables y no el método.
static UIView *AZAOwnView(id o, const char *name) {
    Ivar v = class_getInstanceVariable(object_getClass(o), name);
    id x = v ? object_getIvar(o, v) : nil;
    return [x isKindOfClass:UIView.class] ? x : nil;
}
static UIView *AZAPhoto(WAChatSessionCell *cell) {
    UIView *row = AZAOwnView(cell, "_chatListItemView");
    UIView *p = [row isDescendantOfView:cell] && !row.hidden ? AZAFindPhoto(row) : nil;
    if (p) return p;
    p = AZAOwnView(cell, "_imageViewContactPicture");
    if (p && !p.hidden && p.bounds.size.width >= 24 && [p isDescendantOfView:cell]) return p;
    return AZAFindPhoto(cell.contentView);
}

// ---- Nombre en verde ----
static UIColor *AZAGreen(void) { return [UIColor colorWithRed:0.24 green:0.90 blue:0.42 alpha:1]; }

// El nombre es la etiqueta de más arriba, pegada a la derecha de la foto
static void AZATopLabel(UIView *v, UIView *cell, CGRect photo, BOOL rtl, UILabel **best, CGFloat *y) {
    for (UIView *s in v.subviews) {
        if (s.hidden || s.alpha < 0.05) continue;
        if ([s isKindOfClass:UILabel.class] && ((UILabel *)s).text.length) {
            CGRect f = [s convertRect:s.bounds toView:cell];
            CGFloat gap = rtl ? CGRectGetMinX(photo) - CGRectGetMaxX(f) : CGRectGetMinX(f) - CGRectGetMaxX(photo);
            if (f.size.width > 4 && gap > -4 && gap < 40 && (!*best || CGRectGetMinY(f) < *y - 1)) { *best = (UILabel *)s; *y = CGRectGetMinY(f); }
        }
        AZATopLabel(s, cell, photo, rtl, best, y);
    }
}
static void AZAName(WAChatSessionCell *cell, UIView *photo) {        // photo nil = quitar el verde
    UILabel *was = ((AZAWeak *)objc_getAssociatedObject(cell, &kName)).view, *l = nil;
    if (photo) {
        CGFloat y = 0;
        BOOL rtl = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        AZATopLabel(cell.contentView, cell, [photo convertRect:photo.bounds toView:cell], rtl, &l, &y);
        if (!l) l = was;
    }
    if (was && was != l) {
        UIColor *old = objc_getAssociatedObject(was, &kOldColor);
        if (old && [was.textColor isEqual:AZAGreen()]) was.textColor = old;
        objc_setAssociatedObject(was, &kOldColor, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (l && ![l.textColor isEqual:AZAGreen()]) {
        objc_setAssociatedObject(l, &kOldColor, l.textColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        l.textColor = AZAGreen();
    }
    if (l != was) {
        AZAWeak *w = nil;
        if (l) { w = [AZAWeak new]; w.view = l; }
        objc_setAssociatedObject(cell, &kName, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// ---- Marco y puntito ----
@interface AZARing : UIView
@property (nonatomic) BOOL square;
@end
@implementation AZARing {
    UIView *_dot;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.userInteractionEnabled = NO;
    self.layer.borderWidth = kLine;
    self.layer.borderColor = AZAGreen().CGColor;
    self.layer.zPosition = 10;                              // la foto puede cargar después
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _dot = [UIView new];
    _dot.backgroundColor = AZAGreen();
    _dot.layer.borderColor = [UIColor colorWithWhite:0.05 alpha:1].CGColor;
    _dot.layer.borderWidth = 2;
    [self addSubview:_dot];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, d = MAX(12, round(w * 0.28));
    self.layer.cornerRadius = self.square ? w * 0.22 : w / 2;
    // Abajo a la derecha, por dentro de la forma de la foto (que recorta lo que se sale)
    CGFloat in = self.square ? 1 : w / 2 - (w / 2 - d / 2) * 0.7071 - d / 2;
    _dot.frame = CGRectMake(w - d - in, self.bounds.size.height - d - in, d, d);
    _dot.layer.cornerRadius = d / 2;
}
@end

// ---- Aro de vidrio (status_ring) ----
static UIImage *AZAGlassImage(CGFloat w, BOOL sq) {
    return AZAGlassFrame(CGSizeMake(w, w), sq ? w * 0.22 : w / 2, MIN(5, MAX(3, w * 0.08)));
}
static void AZAGlassOn(id owner, UIView *photo) {                // photo nil = quitar el aro
    UIImageView *g = objc_getAssociatedObject(owner, &kGlass);
    if (!photo) { [g removeFromSuperview]; return; }
    if (!g) {
        g = [UIImageView new];
        g.layer.zPosition = 9;                              // debajo del marco verde de "en línea"
        objc_setAssociatedObject(owner, &kGlass, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != photo) [photo addSubview:g];
    if (!CGRectEqualToRect(g.frame, photo.bounds)) g.frame = photo.bounds;
    UIImage *img = AZAGlassImage(photo.bounds.size.width, [[NSUserDefaults standardUserDefaults] boolForKey:@"square_avatars"]);
    if (g.image != img) g.image = img;
}

// ---- Pestaña Llamadas: mismas fotos cuadradas y mismo aro ----
extern "C" void AZASquarePhoto(UIView *photo);
static NSHashTable *gCallPhotos;
static BOOL AZAInCalls(UIView *v) {
    static Class calls, chat;
    if (!calls) { calls = objc_getClass("WACallHistoryViewController"); chat = objc_getClass("WAChatSessionCell"); }
    for (UIResponder *r = v.nextResponder; r && calls; r = r.nextResponder) {
        if ([r isKindOfClass:calls]) return YES;
        if ([r isKindOfClass:chat] || [r isKindOfClass:UIWindow.class]) return NO;
    }
    return NO;
}
static void AZACallPhoto(UIView *photo) {
    CGFloat w = photo.bounds.size.width;
    if (w < 24 || w > 110 || fabs(w - photo.bounds.size.height) > 6 || !AZAInCalls(photo)) return;
    [gCallPhotos addObject:photo];
    AZASquarePhoto(photo);
    AZAGlassOn(photo, AZAPrefOn(@"status_ring") ? photo : nil);
}

// ---- Tarjetas de estados en Novedades: el mismo marco, alrededor de toda la tarjeta ----
static NSHashTable *gTiles;
static CGFloat AZACorner(UIView *v, CGSize s, int depth) {     // el redondeo de la tarjeta de WhatsApp
    if (v.layer.cornerRadius > 2 && fabs(v.bounds.size.width - s.width) < 3 && fabs(v.bounds.size.height - s.height) < 3) return v.layer.cornerRadius;
    if (depth > 0) for (UIView *x in v.subviews) {
        if (objc_getAssociatedObject(x, &kGlass)) continue;
        CGFloat r = AZACorner(x, s, depth - 1);
        if (r > 0) return r;
    }
    return 0;
}
static void AZATile(UIView *cell) {
    UIImageView *g = objc_getAssociatedObject(cell, &kGlass);
    CGSize s = cell.bounds.size;
    if (!AZAPrefOn(@"status_ring") || s.width < 40 || s.height < 40) { [g removeFromSuperview]; return; }
    [gTiles addObject:cell];
    if (!g) {
        g = [UIImageView new];
        g.layer.zPosition = 50;
        objc_setAssociatedObject(g, &kGlass, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, &kGlass, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (g.superview != cell) [cell addSubview:g];
    if (!CGRectEqualToRect(g.frame, cell.bounds)) g.frame = cell.bounds;
    CGFloat r = AZACorner(cell, s, 4);
    UIImage *img = AZAGlassFrame(s, r > 0 ? MIN(r, MIN(s.width, s.height) / 2) : 16, 3.5);
    if (g.image != img) g.image = img;
}

// ---- Tu foto en la pantalla "Tú" ----
extern "C" void AZASquareBig(UIView *photo);
static NSHashTable *gHeads;
static void AZAMine(UIView *head) {
    [gHeads addObject:head];
    for (NSString *n in @[@"$__lazy_storage_$_profilePhotoBorderView", @"profilePhotoButton", @"$__lazy_storage_$_profilePhotoView"]) {
        UIView *v = AZAOwnView(head, n.UTF8String);
        if (v && v.bounds.size.width > 40) AZASquareBig(v);
    }
    UIView *photo = AZAOwnView(head, "$__lazy_storage_$_profilePhotoView"), *button = AZAOwnView(head, "profilePhotoButton");
    // Si la foto la enseña el botón, el aro va en él para que no quede tapado
    if ([button isKindOfClass:UIButton.class] && button.bounds.size.width > 40 && (((UIButton *)button).currentImage || ((UIButton *)button).currentBackgroundImage)) photo = button;
    BOOL ok = photo && photo.bounds.size.width > 40 && fabs(photo.bounds.size.width - photo.bounds.size.height) < 6;
    if (photo) AZAGlassOn(head, ok && AZAPrefOn(@"status_ring") ? photo : nil);
}

static void AZAPaint(WAChatSessionCell *cell) {
    AZAGlassOn(cell, AZAPrefOn(@"status_ring") ? AZAPhoto(cell) : nil);
    AZARing *ring = objc_getAssociatedObject(cell, &kRing);
    id who = AZAOnlineOn() ? AZAPerson(cell) : nil;
    BOOL online = who && [AZAPresence(cell) isUserOnline:who];
    UIView *photo = online ? AZAPhoto(cell) : nil;
    AZAName(cell, photo);
    if (!photo) { ring.hidden = YES; return; }
    BOOL fresh = !ring || ring.hidden;
    if (!ring) {
        ring = [AZARing new];
        objc_setAssociatedObject(cell, &kRing, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Encima de la foto, siguiendo su forma: cuadrada redondeada o círculo
    if (ring.superview != photo) [photo addSubview:ring];
    BOOL sq = [[NSUserDefaults standardUserDefaults] boolForKey:@"square_avatars"];
    if (ring.square != sq) { ring.square = sq; [ring setNeedsLayout]; }
    if (!CGRectEqualToRect(ring.frame, photo.bounds)) ring.frame = photo.bounds;
    ring.hidden = NO;
    if (fresh && cell.window) {
        ring.alpha = 0;
        [UIView animateWithDuration:0.25 animations:^{ ring.alpha = 1; }];
    } else ring.alpha = 1;
}

static void AZARepaintSoon(void) {
    if (gPainting) return;
    gPainting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gPainting = NO;
        for (WAChatSessionCell *c in gCells.allObjects) if (c.window) AZAPaint(c);
    });
}

// Pedir el dato solo de los chats que se están viendo, y con la lista quieta
static void AZAAskSoon(void) {
    if (gAsking || !AZAOnlineOn()) return;
    gAsking = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gAsking = NO;
        if (!AZAOnlineOn() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        Class U = objc_getClass("WAUserOrGroupJID");
        if (![U respondsToSelector:@selector(withUserJID:)]) return;
        int people = 0, online = 0, asked = 0, photos = 0, modern = 0;
        NSInteger mine = -1;
        for (WAChatSessionCell *c in gCells.allObjects) {
            if (!c.window) continue;
            UIView *t = c.superview;
            while (t && ![t isKindOfClass:UIScrollView.class]) t = t.superview;
            if (((UIScrollView *)t).isDragging || ((UIScrollView *)t).isDecelerating) { AZAAskSoon(); return; }
            id who = AZAPerson(c), p = who ? AZAPresence(c) : nil, j = p ? [U withUserJID:who] : nil;
            if (!j) continue;
            people++;
            if ([p isUserOnline:who]) online++;
            if ([p respondsToSelector:@selector(isUserSubscribed:)] && [p isUserSubscribed:who]) asked++;
            if ([p respondsToSelector:@selector(lastSentPresence)]) mine = (NSInteger)[p lastSentPresence];
            if (AZAPhoto(c)) photos++;
            if (AZAOwnView(c, "_chatListItemView")) modern++;
            [p subscribeToJIDIfNeeded:j groupJID:nil];   // si ya estaba pedido, no hace nada
        }
        static NSString *last;
        NSString *line = [NSString stringWithFormat:@"%d de %d chats a la vista (pedidos %d, fotos %d, filas nuevas %d, yo=%ld, oculto=%d)",
                          online, people, asked, photos, modern, (long)mine, AZAPrefOn(@"hide_online")];
        if (![line isEqualToString:last]) {
            last = line;
            AZALog(@"🟢 en línea: %@", line);               // solo cantidades, nunca quién
        }
    });
}

// ---------------------------------------------------------------------
static void (*gChanged)(id, SEL, id, NSUInteger, id) = NULL;
static void AZAChanged(id self, SEL _cmd, id conn, NSUInteger presence, id jid) {
    gChanged(self, _cmd, conn, presence, jid);
    if (AZAOnlineOn()) dispatch_async(dispatch_get_main_queue(), ^{ AZARepaintSoon(); });
}

%hook WAChatSessionCell
- (void)layoutSubviews {
    %orig;
    [gCells addObject:self];
    AZAPaint(self);
    AZAAskSoon();
    if (AZAOnlineOn()) AZARepaintSoon();
}
- (void)setChatSession:(id)s { %orig; AZAPaint(self); }
%end

%hook _TtC18WAUpdatesTabStatus23WAUpdatesStatusTileCell
- (void)layoutSubviews { %orig; AZATile((UIView *)self); }
%end

%hook WASettingsProfileHeaderView
- (void)layoutSubviews { %orig; AZAMine((UIView *)self); }
%end

%hook WDSProfilePhotoView
- (void)layoutSubviews { %orig; AZACallPhoto((UIView *)self); }
- (void)didMoveToWindow { %orig; if (((UIView *)self).window) AZACallPhoto((UIView *)self); }
%end

%ctor {
    gCells = [NSHashTable weakObjectsHashTable];
    gCallPhotos = [NSHashTable weakObjectsHashTable];
    gTiles = [NSHashTable weakObjectsHashTable];
    gHeads = [NSHashTable weakObjectsHashTable];
    %init;
    BOOL (^install)(void) = ^BOOL{
        if (gChanged) return YES;
        Method m = class_getInstanceMethod(objc_getClass("WAChatManager"), NSSelectorFromString(@"xmppConnection:presenceChanged:forJID:"));
        if (!m) return NO;
        gChanged = (void (*)(id, SEL, id, NSUInteger, id))method_getImplementation(m);
        method_setImplementation(m, (IMP)AZAChanged);
        return YES;
    };
    BOOL ok = install();
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        AZALog(@"🧩 contorno en línea: %d", ok || install());
        // Tras perder la conexión hay que volver a pedirlo
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:45 repeats:YES block:^(NSTimer *x) { AZAAskSoon(); }];
        t.tolerance = 10;
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZAAskSoon(); AZARepaintSoon(); });
    }];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        // Al mostrar u ocultar tu "en línea", avisarle a WhatsApp en el momento
        if ([n.object isEqual:@"hide_online"] || [n.object isEqual:@"ghost_mode"])
            dispatch_async(dispatch_get_main_queue(), ^{
                for (WAChatSessionCell *c in gCells.allObjects) {
                    id p = AZAPresence(c);
                    if (![p respondsToSelector:@selector(sendPresence)]) continue;
                    [p sendPresence];
                    break;
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    AZAAskSoon(); AZARepaintSoon();
                });
            });
        if ([@[@"online_ring", @"square_avatars", @"status_ring"] containsObject:n.object ?: @""])
            dispatch_async(dispatch_get_main_queue(), ^{ for (WAChatSessionCell *c in gCells.allObjects) AZAPaint(c); for (UIView *p in gCallPhotos.allObjects) AZACallPhoto(p);
                for (UIView *v in gTiles.allObjects) AZATile(v); for (UIView *v in gHeads.allObjects) AZAMine(v);
                AZAAskSoon(); });
    }];
}
