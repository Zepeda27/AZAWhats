#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — "AW" en la barra de abajo (aw_tab)
// La barra de WhatsApp es una pastilla de vidrio dentro de WATabBar. No se le
// agrega una pestaña: WhatsApp cuenta las suyas por posición y una de más podría
// cerrarlo. En su lugar la barra se hace un poco más angosta y al lado va un
// círculo de vidrio de la misma altura, como el de buscar en las apps de iOS 26.
// Va dentro de la barra, así que se esconde y se mueve con ella.
// Si la barra no es como se espera, no se toca y queda el botón flotante.
// =====================================================================

extern "C" void AZAOpenSettings(void);
extern "C" void AZAFloatHidden(BOOL hide);
extern "C" BOOL AZAMenuInBar(void);          // ya está como icono de la barra (AZATabs.m)

@interface WATabBar : UITabBar
@end

static NSString *const kBoot = @"aza_tab_boot";
static const CGFloat kGap = 8;
static __weak UITabBar *gBar;
static UIView *gAW;
static BOOL gSlim, gGaveUp;                 // barra angosta / no se pudo en este iPhone
static CGFloat gCut;                        // cuánto se angosta
static int gTries;

static BOOL AZATabOn(void) {
    return !gGaveUp && AZAPrefOn(@"aw_tab") && !AZAMenuInBar() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

// La pastilla: lo ancho que no llega a las orillas (con menos pestañas es más corta)
static UIView *AZAPill(UIView *v, UITabBar *bar, int depth) {
    CGFloat w = bar.bounds.size.width;
    for (UIView *s in v.subviews) {
        if (s == gAW || s.hidden) continue;
        CGRect f = [s convertRect:s.bounds toView:bar];
        if (f.size.height >= 44 && f.size.height <= 80 && f.size.width > MAX(120, w * 0.12 * MIN(5, bar.items.count)) && CGRectGetMinX(f) >= 8 && CGRectGetMaxX(f) <= w - 8) return s;
        UIView *deep = depth > 0 ? AZAPill(s, bar, depth - 1) : nil;
        if (deep) return deep;
    }
    return nil;
}

// Sin UIButton a propósito: WhatsApp busca sus pestañas contando los UIControl que hay
// dentro de la barra (wa_tabButtonGroups) y contaría este como una más.
@interface AZAWBubble : UIView
@end
@implementation AZAWBubble {
    UIVisualEffectView *_glass;
    UILabel *_b;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    UIVisualEffect *fx = nil;
    Class g = NSClassFromString(@"UIGlassEffect");
    SEL make = NSSelectorFromString(@"effectWithStyle:"), touch = NSSelectorFromString(@"setInteractive:");
    if ([g respondsToSelector:make]) {
        fx = ((id (*)(id, SEL, NSInteger))objc_msgSend)(g, make, 0);
        if ([fx respondsToSelector:touch]) ((void (*)(id, SEL, BOOL))objc_msgSend)(fx, touch, YES);
    }
    _glass = [[UIVisualEffectView alloc] initWithEffect:fx ?: [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
    if (!fx) { _glass.clipsToBounds = YES; _glass.layer.borderWidth = 0.5; _glass.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor; }
    [self addSubview:_glass];
    _b = [UILabel new];
    _b.text = @"AW";
    _b.textColor = UIColor.labelColor;
    _b.textAlignment = NSTextAlignmentCenter;
    _b.font = [UIFont systemFontOfSize:20 weight:UIFontWeightHeavy];
    [_glass.contentView addSubview:_b];
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(open)]];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"AZAWhats";
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _glass.bounds = self.bounds;            // frame no: puede estar agrandado mientras se presiona
    _glass.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    _glass.layer.cornerRadius = self.bounds.size.height / 2;
    _b.frame = _glass.contentView.bounds;
}
- (void)open { AZAOpenSettings(); }
- (void)press:(BOOL)down {
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_glass.transform = down ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
    } completion:nil];
}
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { [self press:YES]; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e {}
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { [self press:NO]; }
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { [self press:NO]; }
- (BOOL)accessibilityActivate { [self open]; return YES; }
// Los gestos de la barra (cambiar de pestaña, mantener presionado) no cuentan aquí
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { return [g.view isDescendantOfView:self]; }
@end

static void AZABootMark(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:[d integerForKey:kBoot] + 1 forKey:kBoot];
    [d synchronize];
    void (^ok)(void) = ^{ if ([d integerForKey:kBoot]) [d setInteger:0 forKey:kBoot]; };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ok);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { ok(); }];
}

static CGRect AZASlimFrame(UIView *bar, CGRect f) {
    CGFloat full = bar.superview.bounds.size.width;
    if (gSlim && AZATabOn() && full > 200 && f.size.width > full - gCut + 0.5) f.size.width = full - gCut;
    return f;
}
static void AZARefit(UITabBar *bar) {         // fuera de layoutSubviews, para no dar vueltas
    dispatch_async(dispatch_get_main_queue(), ^{
        CGFloat full = bar.superview.bounds.size.width;
        if (full < 200) return;
        CGRect f = bar.frame;
        f.size.width = full;                  // setFrame: la angosta si toca
        bar.frame = f;
        [bar setNeedsLayout];
    });
}
static void AZARemove(UITabBar *bar) {
    BOOL was = gSlim;
    gSlim = NO; gTries = 0;
    [gAW removeFromSuperview]; gAW = nil;
    AZAFloatHidden(NO);
    if (was) AZARefit(bar);
}

static void AZAPlace(UITabBar *bar) {
    CGFloat full = bar.superview.bounds.size.width;
    if (!AZATabOn()) { if (gSlim || gAW) AZARemove(bar); return; }
    if (!bar.window || full < 200 || bar.items.count < 2) return;
    UIView *pill = AZAPill(bar, bar, 2);
    if (!pill) {
        static BOOL told;
        if (!told && !gSlim) { told = YES; AZALog(@"🅰️ AW en la barra: esta barra no es de las nuevas, queda el botón flotante"); }
        return;
    }
    CGRect p = [pill convertRect:pill.bounds toView:bar];
    if (!gSlim) {
        AZABootMark();
        gCut = p.size.height + kGap;
        gSlim = YES;
        AZARefit(bar);
        return;
    }
    // ¿De verdad se hizo angosta, con todo adentro?
    if (bar.bounds.size.width > full - gCut + 1 || CGRectGetMaxX(p) > bar.bounds.size.width + 1) {
        if (++gTries < 6) { AZARefit(bar); return; }
        AZALog(@"🅰️ AW en la barra: no se pudo angostar (barra %.0f de %.0f, pastilla %.0f), queda el botón flotante", bar.bounds.size.width, full, CGRectGetMaxX(p));
        gGaveUp = YES;
        AZARemove(bar);
        return;
    }
    gTries = 0;
    if (!gAW) {
        gAW = [AZAWBubble new];
        AZALog(@"🅰️ AW en la barra: puesto (%.0f de alto, %lu pestañas)", p.size.height, (unsigned long)bar.items.count);
    }
    if (gAW.superview != bar) [bar addSubview:gAW];
    CGFloat h = p.size.height;
    CGRect f = CGRectMake(CGRectGetMaxX(p) + kGap, CGRectGetMinY(p), h, h);
    if (!CGRectEqualToRect(gAW.frame, f)) gAW.frame = f;
    AZAFloatHidden(YES);
}

%hook WATabBar
- (void)setFrame:(CGRect)f { %orig(AZASlimFrame(self, f)); }
- (void)layoutSubviews {
    %orig;
    gBar = self;
    AZAPlace(self);
}
// El círculo queda fuera del borde de la barra angosta: hay que decirle a iOS que también se toca
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    if (gAW.superview == self && !self.hidden && self.alpha > 0.01 && self.userInteractionEnabled && CGRectContainsPoint(CGRectInset(gAW.frame, -4, -4), p))
        return gAW;
    return %orig;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    return %orig || (gAW.superview == self && CGRectContainsPoint(gAW.frame, p));
}
%end

%ctor {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([d integerForKey:kBoot] >= 2) {
        [d removeObjectForKey:kBoot];
        [d setBool:NO forKey:@"aw_tab"];
        AZALog(@"🅰️ AW en la barra: WhatsApp se cerró dos veces al abrir; opción apagada");
    }
    if (!objc_getClass("WATabBar")) return;
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (![n.object isEqual:@"aw_tab"]) return;
        gGaveUp = NO; gTries = 0;
        dispatch_async(dispatch_get_main_queue(), ^{ [gBar setNeedsLayout]; });
    }];
}
