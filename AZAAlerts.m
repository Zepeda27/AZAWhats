#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZAGuest.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Avisos propios y abrir un chat
// Los avisos los guarda iOS y salen aunque WhatsApp esté cerrado. Llegan a la misma
// puerta que los de WhatsApp (WANotificationHandler): los nuestros se reconocen por
// su llave "aza." y no pasan de ahí.
// El chat se abre igual que cuando se toca un aviso de WhatsApp: WAChatPresenter.
// (revisado en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

@interface NSObject (AZAAlerts)
+ (id)forChatSession:(id)session;
- (id)addBlock:(void (^)(id chat))block;
- (void)setChatBarPrefilledText:(id)rich;
- (void)openChatWithPresenter:(id)presenter animated:(BOOL)animated;
- (id)savedReply;
@end

static UIWindow *AZAWindow(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) return w;
    return nil;
}

NSString *AZASpan(NSTimeInterval s) {
    long m = MAX(1, lround(s / 60)), h = lround(s / 3600), d = lround(s / 86400);
    if (m < 60) return [NSString stringWithFormat:@"%ld min", m];
    if (h < 24) return [NSString stringWithFormat:@"%ld h", MAX(1, h)];
    if (d < 60) return d == 1 ? T(@"1 día", @"1 day") : [NSString stringWithFormat:T(@"%ld días", @"%ld days"), d];
    if (d < 700) return [NSString stringWithFormat:T(@"%ld meses", @"%ld months"), lround(d / 30.4)];
    return [NSString stringWithFormat:T(@"%ld años", @"%ld years"), lround(d / 365.25)];
}

#pragma mark - Abrir un chat

static void AZAGo(AZAChat *chat, NSString *text) {
    Class p = objc_getClass("WAChatPresenter");
    id app = UIApplication.sharedApplication.delegate;
    Class rich = objc_getClass("WARichText");
    if (![p respondsToSelector:@selector(forChatSession:)] || ![p instancesRespondToSelector:@selector(addBlock:)] || ![rich instancesRespondToSelector:@selector(initWithString:)]
        || ![app respondsToSelector:@selector(openChatWithPresenter:animated:)]) {
        AZALog(@"💬 abrir chat: esta versión de WhatsApp es distinta");
        if (text.length) UIPasteboard.generalPasteboard.string = text;
        AZAToast(@"exclamationmark.bubble", T(@"No se pudo abrir el chat", @"Couldn't open the chat"),
                 text.length ? T(@"El mensaje quedó copiado: pégalo tú.", @"The message was copied: paste it yourself.") : nil, nil);
        return;
    }
    @try {
        // Poner el texto borra lo que hubiera a medio escribir en ese chat: si hay algo, mejor copiado
        id draft = [chat.session respondsToSelector:@selector(savedReply)] ? [chat.session savedReply] : nil;
        id old = [draft respondsToSelector:@selector(text)] ? [(UILabel *)draft text] : nil;            // WARichText
        if ([old respondsToSelector:@selector(string)]) old = [(NSAttributedString *)old string];
        BOOL busy = text.length && [old isKindOfClass:NSString.class] && [old length] && ![old isEqualToString:text];
        id presenter = [p forChatSession:chat.session];
        if (text.length && !busy) {
            id msg = [[rich alloc] initWithString:text];
            presenter = [presenter addBlock:^(id vc) { if ([vc respondsToSelector:@selector(setChatBarPrefilledText:)]) [vc setChatBarPrefilledText:msg]; }] ?: presenter;
        }
        [app openChatWithPresenter:presenter animated:NO];
        AZALog(@"💬 abrir chat%@", busy ? @" (ya había algo escrito: texto copiado)" : text.length ? @" con texto" : @"");
        if (busy) {
            UIPasteboard.generalPasteboard.string = text;
            AZAToast(@"doc.on.clipboard", T(@"Tu mensaje está copiado", @"Your message was copied"),
                     T(@"Ya tenías algo a medio escribir aquí; no lo borré. Pega el mensaje donde quieras.", @"You already had a draft here; I kept it. Paste the message where you want."), nil);
        }
    } @catch (NSException *e) { AZALog(@"💬 abrir chat: %@", e.name); }
}

void AZAOpenSession(id session) {
    AZAChat *c = [AZAChat new];
    c.session = session;
    if (session) AZAGo(c, nil);
}

static void AZATry(NSString *jid, NSString *other, NSString *text, int tries) {
    // Al abrir WhatsApp desde un aviso, sus chats tardan un momento en estar listos
    NSArray<AZAChat *> *all = AZAWAContext() ? AZAChatList() : @[];
    if (!all.count && tries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZATry(jid, other, text, tries - 1); });
        return;
    }
    AZAChat *chat = nil;
    for (AZAChat *c in all) {
        for (NSString *k in @[jid ?: @"", other ?: @""]) if (k.length && ([c.jid isEqual:k] || [c.other isEqual:k])) { chat = c; break; }
        if (chat) break;
    }
    if (!chat.session) {
        AZALog(@"💬 abrir chat: no está entre %lu", (unsigned long)all.count);
        if (text.length) UIPasteboard.generalPasteboard.string = text;
        AZAToast(@"questionmark.bubble", T(@"No encontré ese chat", @"Couldn't find that chat"),
                 text.length ? T(@"Puede estar borrado o bloqueado. El mensaje quedó copiado.", @"It may be deleted or locked. The message was copied.")
                             : T(@"Puede estar borrado o bloqueado.", @"It may be deleted or locked."), nil);
        return;
    }
    UIViewController *root = AZAWindow().rootViewController, *up = root.presentedViewController;
    UIViewController *first = [up isKindOfClass:UINavigationController.class] ? ((UINavigationController *)up).viewControllers.firstObject : up;
    if (up && [NSStringFromClass(first.class) hasPrefix:@"AZA"]) [root dismissViewControllerAnimated:YES completion:^{ AZAGo(chat, text); }];
    else AZAGo(chat, text);
}
void AZAOpenChat(NSString *jid, NSString *other, NSString *text) { AZATry(jid, other, text, 40); }

#pragma mark - Avisos

void AZAAskAlerts(void (^done)(BOOL)) {
    [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                                                                      completionHandler:^(BOOL ok, NSError *e) {
        if (!ok) AZALog(@"⏰ avisos: sin permiso %@", e.localizedDescription ?: @"");
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok); });
    }];
}
void AZARemind(NSString *key, NSString *title, NSString *body, NSDate *when, NSDictionary *info) {
    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
    c.title = title; c.body = body; c.sound = UNNotificationSound.defaultSound; c.userInfo = info ?: @{};
    NSTimeInterval left = when.timeIntervalSinceNow;
    UNNotificationTrigger *t = left < 90 ? [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:MAX(1, left) repeats:NO]
        : [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:[NSCalendar.currentCalendar components:
              NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:when] repeats:NO];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:key content:c trigger:t]
                                                         withCompletionHandler:^(NSError *e) { AZALog(@"⏰ aviso para dentro de %.0f min%@", left / 60, e ? [@": " stringByAppendingString:e.localizedDescription] : @""); }];
}
void AZAUnremind(NSString *key) {
    [UNUserNotificationCenter.currentNotificationCenter removePendingNotificationRequestsWithIdentifiers:@[key]];
    [UNUserNotificationCenter.currentNotificationCenter removeDeliveredNotificationsWithIdentifiers:@[key]];
}

static NSMutableDictionary<NSString *, void (^)(NSDictionary *)> *gTaps;
void AZAOnAlert(NSString *prefix, void (^tapped)(NSDictionary *)) {
    if (!gTaps) gTaps = [NSMutableDictionary dictionary];
    gTaps[prefix] = tapped;
}
static BOOL AZAOurs(UNNotification *n) { return [n.request.identifier hasPrefix:@"aza."]; }

static void (*oShow)(id, SEL, id, UNNotification *, void (^)(UNNotificationPresentationOptions));
static void nShow(id self, SEL _cmd, id center, UNNotification *n, void (^done)(UNNotificationPresentationOptions)) {
    if (AZAGuestOn()) { done(UNNotificationPresentationOptionNone); return; }       // prestado: nada de otras personas
    if (!AZAOurs(n)) { oShow(self, _cmd, center, n, done); return; }
    done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound);
}
static void (*oTap)(id, SEL, id, UNNotificationResponse *, void (^)(void));
static void nTap(id self, SEL _cmd, id center, UNNotificationResponse *r, void (^done)(void)) {
    if (!AZAOurs(r.notification)) { oTap(self, _cmd, center, r, done); return; }
    NSString *key = r.notification.request.identifier;
    NSDictionary *info = r.notification.request.content.userInfo;
    if ([r.actionIdentifier isEqualToString:UNNotificationDefaultActionIdentifier])
        dispatch_async(dispatch_get_main_queue(), ^{
            AZALog(@"⏰ aviso tocado: %@", [key componentsSeparatedByString:@"."].count > 1 ? [key componentsSeparatedByString:@"."][1] : key);
            for (NSString *p in gTaps) if ([key hasPrefix:p]) gTaps[p](info);
        });
    done();
}

__attribute__((constructor)) static void AZAAlertsLoad(void) {
    Class c = objc_getClass("WANotificationHandler");
    struct { SEL sel; void *to; void **old; } h[] = {
        { @selector(userNotificationCenter:willPresentNotification:withCompletionHandler:), (void *)nShow, (void **)&oShow },
        { @selector(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:), (void *)nTap, (void **)&oTap },
    };
    for (int i = 0; i < 2; i++) {
        Method m = c ? class_getInstanceMethod(c, h[i].sel) : NULL;
        if (!m || strcmp(method_getTypeEncoding(m) ?: "", "v40@0:8@16@24@?32")) { AZALog(@"⏰ avisos: esta versión de WhatsApp es distinta"); return; }
    }
    for (int i = 0; i < 2; i++) {
        Method m = class_getInstanceMethod(c, h[i].sel);
        *h[i].old = (void *)method_getImplementation(m);
        if (!class_addMethod(c, h[i].sel, (IMP)h[i].to, method_getTypeEncoding(m))) method_setImplementation(m, (IMP)h[i].to);
    }
}

#pragma mark - Letrerito

@interface AZAToastView : UIVisualEffectView
@property (nonatomic, copy) void (^tap)(void), (^press)(void);
@end
@implementation AZAToastView
- (void)go { void (^t)(void) = self.tap; [self away]; if (t) t(); }
- (void)pressed { void (^p)(void) = self.press; [self away]; if (p) p(); }
- (void)away {
    self.tap = self.press = nil;
    [UIView animateWithDuration:0.25 animations:^{ self.alpha = 0; self.transform = CGAffineTransformMakeTranslation(0, -30); } completion:^(BOOL f) { [self removeFromSuperview]; }];
}
@end

void AZAToast(NSString *icon, NSString *title, NSString *info, void (^tap)(void)) { AZAToastButton(icon, title, info, tap, nil, nil, 6); }
void AZAToastButton(NSString *icon, NSString *title, NSString *info, void (^tap)(void), NSString *button, void (^press)(void), double secs) {
    static __weak AZAToastView *last;
    [last removeFromSuperview];
    UIWindow *w = AZAWindow();
    if (!w) return;
    AZAToastView *v = [[AZAToastView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    last = v;
    v.tap = tap;
    v.layer.cornerRadius = 22; v.layer.cornerCurve = kCACornerCurveContinuous; v.clipsToBounds = YES;
    NSMutableArray *text = [NSMutableArray arrayWithObject:AZAText(title, 15, UIFontWeightSemibold, UIColor.labelColor)];
    if (info.length) [text addObject:AZAText(info, 13, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    NSMutableArray *row = [NSMutableArray arrayWithObjects:AZASymbol(icon, [AZATheme accent]), AZAStack(UILayoutConstraintAxisVertical, 2, text), nil];
    if (button.length) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:button forState:UIControlStateNormal];
        [b setTitleColor:AZAInkOn([AZATheme accent]) forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
        b.backgroundColor = [AZATheme accent];
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
        b.layer.cornerRadius = 18;
        [b.heightAnchor constraintEqualToConstant:36].active = YES;
        AZAKeep(b);
        v.press = press;
        [b addTarget:v action:@selector(pressed) forControlEvents:UIControlEventTouchUpInside];
        [row addObject:b];
    } else if (tap) [row addObject:AZAArrow()];
    UIStackView *st = AZAStack(UILayoutConstraintAxisHorizontal, 12, row);
    st.translatesAutoresizingMaskIntoConstraints = v.translatesAutoresizingMaskIntoConstraints = NO;
    [v.contentView addSubview:st];
    [w addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [st.topAnchor constraintEqualToAnchor:v.contentView.topAnchor constant:12], [st.bottomAnchor constraintEqualToAnchor:v.contentView.bottomAnchor constant:-12],
        [st.leadingAnchor constraintEqualToAnchor:v.contentView.leadingAnchor constant:16], [st.trailingAnchor constraintEqualToAnchor:v.contentView.trailingAnchor constant:-16],
        [v.topAnchor constraintEqualToAnchor:w.safeAreaLayoutGuide.topAnchor constant:6],
        [v.leadingAnchor constraintEqualToAnchor:w.leadingAnchor constant:14], [v.trailingAnchor constraintEqualToAnchor:w.trailingAnchor constant:-14],
    ]];
    [v addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:v action:@selector(go)]];
    v.alpha = 0; v.transform = CGAffineTransformMakeTranslation(0, -30);
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{ v.alpha = 1; v.transform = CGAffineTransformIdentity; } completion:nil];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, title);
    __weak AZAToastView *me = v;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [me away]; });
}
