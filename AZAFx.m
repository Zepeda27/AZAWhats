#import <UIKit/UIKit.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Efecto al enviar (send_fx), tipo iMessage
// Cuando mandas un mensaje con ciertos emojis o palabras, cae un efecto en la pantalla:
// confeti, corazones, globos o destellos. Es solo adorno, dentro de WhatsApp; no toca el mensaje
// ni se envía nada de más. El aviso "ya salió un texto" lo da AZAUndoSend (AZAMessageSent), así
// que respeta "Deshacer envío": el efecto cae cuando el mensaje de verdad se va.
// =====================================================================

static UIWindow *AZAKeyWin(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) return w;
    }
    return nil;
}
static BOOL AZAHas(NSString *t, NSArray<NSString *> *subs) {
    for (NSString *s in subs) if ([t rangeOfString:s options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}
// 0 nada, 1 confeti, 2 corazones, 3 globos, 4 destellos
static int AZAEffectFor(NSString *t) {
    if (!t.length) return 0;
    if (AZAHas(t, @[@"🎉", @"🥳", @"🎊", @"felicidades", @"feliz cumple", @"felíz cumple", @"happy birthday"])) return 1;
    if (AZAHas(t, @[@"❤️", @"😍", @"🥰", @"💕", @"💖", @"😘", @"💘", @"💓", @"💞", @"te amo", @"te quiero", @"i love you"])) return 2;
    if (AZAHas(t, @[@"🎈", @"globos"])) return 3;
    if (AZAHas(t, @[@"🎆", @"🎇", @"✨", @"⭐", @"🌟", @"feliz año", @"felíz año", @"happy new year"])) return 4;
    return 0;
}

static UIImage *AZARect(UIColor *c, CGFloat w, CGFloat h) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [c setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, w, h) cornerRadius:MIN(w, h) * 0.3] fill]; }];
}
static UIImage *AZAOval(UIColor *c, CGFloat w, CGFloat h) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [c setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, w, h)] fill]; }];
}
static UIImage *AZASym(NSString *name, UIColor *c, CGFloat pt) {
    UIImage *i = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightBold]];
    if (!i) return nil;
    i = [i imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:i.size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [i drawAtPoint:CGPointZero]; }];
}
static CAEmitterCell *AZACell(UIImage *img, float birth, float life, float vel, float scale) {
    CAEmitterCell *c = [CAEmitterCell emitterCell];
    c.contents = (id)img.CGImage;
    c.birthRate = birth; c.lifetime = life; c.velocity = vel; c.velocityRange = vel * 0.4;
    c.scale = scale; c.scaleRange = scale * 0.4;
    c.color = UIColor.whiteColor.CGColor;                           // deja el color propio de la imagen
    return c;
}

static CFAbsoluteTime gLast;
static void AZAPlay(int fx) {
    UIWindow *w = AZAKeyWin();
    if (!w || CFAbsoluteTimeGetCurrent() - gLast < 1.2) return;
    gLast = CFAbsoluteTimeGetCurrent();
    CGFloat W = w.bounds.size.width, H = w.bounds.size.height;
    UIView *over = [[UIView alloc] initWithFrame:w.bounds];
    over.userInteractionEnabled = NO;
    over.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [w addSubview:over];
    CAEmitterLayer *em = [CAEmitterLayer layer];
    NSMutableArray *cells = [NSMutableArray array];
    float stop = 0.6, gone = 4.6;

    if (fx == 1) {                                                  // confeti: cae desde arriba
        em.emitterPosition = CGPointMake(W / 2, -12);
        em.emitterSize = CGSizeMake(W, 1);
        em.emitterShape = kCAEmitterLayerLine;
        em.emitterMode = kCAEmitterLayerOutline;
        for (UIColor *c in @[UIColor.systemRedColor, UIColor.systemBlueColor, UIColor.systemGreenColor, UIColor.systemYellowColor, UIColor.systemPinkColor, UIColor.systemOrangeColor, UIColor.systemPurpleColor]) {
            CAEmitterCell *cell = AZACell(AZARect(c, 13, 8), 7, 4.5, 190, 0.7);
            cell.emissionLongitude = M_PI_2; cell.emissionRange = M_PI / 7;
            cell.yAcceleration = 300; cell.spin = 4; cell.spinRange = 7;
            [cells addObject:cell];
        }
    } else if (fx == 2 || fx == 3) {                                // corazones / globos: suben desde abajo
        BOOL hearts = fx == 2;
        em.emitterPosition = CGPointMake(W / 2, H + 12);
        em.emitterSize = CGSizeMake(W * 0.92, 1);
        em.emitterShape = kCAEmitterLayerLine;
        em.emitterMode = kCAEmitterLayerOutline;
        NSArray *imgs = hearts
            ? @[AZASym(@"heart.fill", UIColor.systemRedColor, 30) ?: AZAOval(UIColor.systemRedColor, 28, 28), AZASym(@"heart.fill", UIColor.systemPinkColor, 26) ?: AZAOval(UIColor.systemPinkColor, 24, 24)]
            : @[AZAOval(UIColor.systemRedColor, 34, 44), AZAOval(UIColor.systemBlueColor, 34, 44), AZAOval(UIColor.systemGreenColor, 34, 44), AZAOval(UIColor.systemYellowColor, 34, 44), AZAOval(UIColor.systemPurpleColor, 34, 44)];
        for (UIImage *i in imgs) {
            CAEmitterCell *cell = AZACell(i, hearts ? 5 : 3.5, 5, hearts ? 240 : 150, hearts ? 0.55 : 0.7);
            cell.emissionLongitude = -M_PI_2; cell.emissionRange = M_PI / 10;
            cell.yAcceleration = hearts ? -30 : -12; cell.alphaSpeed = -0.22;
            cell.spin = hearts ? 0.6 : 0.3; cell.spinRange = 1;
            [cells addObject:cell];
        }
        stop = 0.8; gone = 5.2;
    } else {                                                        // destellos: por toda la pantalla
        em.emitterPosition = CGPointMake(W / 2, H / 2);
        em.emitterSize = CGSizeMake(W, H);
        em.emitterShape = kCAEmitterLayerRectangle;
        for (UIColor *c in @[[UIColor colorWithRed:1 green:0.85 blue:0.3 alpha:1], UIColor.whiteColor]) {
            CAEmitterCell *cell = AZACell(AZASym(@"sparkle", c, 26) ?: AZAOval(c, 10, 10), 24, 1.3, 12, 0.22);
            cell.scaleSpeed = 0.3; cell.alphaSpeed = -0.8; cell.spin = 2; cell.spinRange = 3;
            [cells addObject:cell];
        }
        stop = 0.7; gone = 2.6;
    }
    em.emitterCells = cells;
    [over.layer addSublayer:em];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(stop * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ em.birthRate = 0; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(gone * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [UIView animateWithDuration:0.4 animations:^{ over.alpha = 0; } completion:^(BOOL f) { [over removeFromSuperview]; }]; });
    AZALog(@"✨ efecto al enviar: %d", fx);
}

__attribute__((constructor)) static void AZAFxLoad(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:@"AZAMessageSent" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (!AZAPrefOn(@"send_fx")) return;
        NSString *t = [n.object isKindOfClass:NSString.class] ? n.object : nil;
        int fx = AZAEffectFor(t);
        if (fx) AZAPlay(fx);
    }];
}
