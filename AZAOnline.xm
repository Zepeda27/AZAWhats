#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Contorno verde en la foto de quien está en línea (online_ring)
// Solo en la lista de chats y solo mientras se ve en pantalla. Es el mismo dato
// que WhatsApp enseña al abrir el chat, así que respeta la privacidad de cada
// quien. A propósito: ni avisos de "se conectó" ni historial de horas.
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

static const CGFloat kLine = 3;
static char kRing;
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

static void AZAPaint(WAChatSessionCell *cell) {
    UIView *ring = objc_getAssociatedObject(cell, &kRing);
    id who = AZAOnlineOn() ? AZAPerson(cell) : nil;
    BOOL online = who && [AZAPresence(cell) isUserOnline:who];
    UIView *photo = online ? AZAPhoto(cell) : nil;
    if (!photo) { ring.hidden = YES; return; }
    BOOL fresh = !ring || ring.hidden;
    if (!ring) {
        ring = [UIView new];
        ring.userInteractionEnabled = NO;
        ring.layer.borderWidth = kLine;
        ring.layer.borderColor = [UIColor colorWithRed:0.10 green:0.88 blue:0.40 alpha:1].CGColor;
        ring.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        ring.isAccessibilityElement = NO;
        ring.layer.zPosition = 10;                          // la foto puede cargar después
        objc_setAssociatedObject(cell, &kRing, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Encima de la foto, siguiendo su forma: cuadrada redondeada o círculo
    if (ring.superview != photo) [photo addSubview:ring];
    CGRect b = photo.bounds;
    if (!CGRectEqualToRect(ring.frame, b)) ring.frame = b;
    CGFloat r = [[NSUserDefaults standardUserDefaults] boolForKey:@"square_avatars"] ? b.size.width * 0.22 : b.size.width / 2;
    if (ring.layer.cornerRadius != r) ring.layer.cornerRadius = r;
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
}
- (void)setChatSession:(id)s { %orig; AZAPaint(self); }
%end

%ctor {
    gCells = [NSHashTable weakObjectsHashTable];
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
        if ([n.object isEqual:@"online_ring"] || [n.object isEqual:@"square_avatars"])
            dispatch_async(dispatch_get_main_queue(), ^{ for (WAChatSessionCell *c in gCells.allObjects) AZAPaint(c); AZAAskSoon(); });
    }];
}
