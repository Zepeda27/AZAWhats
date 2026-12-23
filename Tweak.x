#import <UIKit/UIKit.h>
#import "AZASettingsController.h"
#import "AZATheme.h"

// =====================================================================
// AZAWhats — entrada dentro de los Ajustes de WhatsApp.
// Reconoce la pantalla de Ajustes por sus opciones (Listas, Cuenta...)
// y funciona tanto con listas viejas como con el diseño nuevo (Liquid
// Glass). Además deja un botón "AW" como acceso garantizado.
// =====================================================================

static const NSInteger kAZATag = 990027;

static UIViewController *AZATopViewController(void) {
    UIWindow *key = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class]) {
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                if (w.isKeyWindow) { key = w; break; }
            }
        }
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

void AZAOpenSettings(void) {          // también la usan AZATabAW.xm y AZATabs.m
    AZASettingsController *s = [AZASettingsController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:s];
    s.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
            target:nav action:@selector(dismissAZA)];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [AZATopViewController() presentViewController:nav animated:YES completion:nil];
}

// El botón flotante sobra cuando "AW" está en la barra de abajo: al lado (AZATabAW.xm) o como icono (AZATabs.m)
static BOOL gFloatHidden = NO;
void AZAFloatHiddenBy(int who, BOOL hide) {
    static int why = 0;
    why = hide ? why | who : why & ~who;
    if (gFloatHidden == (why != 0)) return;
    gFloatHidden = why != 0;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)s).windows) [w viewWithTag:(kAZATag + 1)].hidden = gFloatHidden;
}
void AZAFloatHidden(BOOL hide) { AZAFloatHiddenBy(1, hide); }

@interface UINavigationController (AZA)
- (void)dismissAZA;
@end
@implementation UINavigationController (AZA)
- (void)dismissAZA { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

// Primer scroll (lista vieja UITableView o nueva UICollectionView)
static UIScrollView *AZAFindScroll(UIView *v) {
    if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class])
        return (UIScrollView *)v;
    for (UIView *s in v.subviews) {
        UIScrollView *r = AZAFindScroll(s);
        if (r) return r;
    }
    return nil;
}

// ¿La vista contiene las opciones típicas de los Ajustes?
static BOOL AZAHasSettingsLabel(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)v).text ?: @"";
        if ([t isEqualToString:@"Listas"] || [t isEqualToString:@"Lists"] ||
            [t isEqualToString:@"Destacados"] || [t isEqualToString:@"Starred"] ||
            [t isEqualToString:@"Cuenta"] || [t isEqualToString:@"Account"] ||
            [t isEqualToString:@"Historial de chat"] || [t isEqualToString:@"Chat history"])
            return YES;
    }
    for (UIView *s in v.subviews) if (AZAHasSettingsLabel(s)) return YES;
    return NO;
}

// ---------------------------------------------------------------------
// Acceso garantizado: botón "AW"
// ---------------------------------------------------------------------
@interface UIWindow (AZA)
- (void)azaAddButton;
- (void)azaTap;
- (void)azaDrag:(UIPanGestureRecognizer *)g;
@end

%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self azaAddButton]; });
    });
}
%new
- (void)azaAddButton {
    if ([self viewWithTag:(kAZATag + 1)]) return;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = kAZATag + 1;
    b.frame = CGRectMake(self.bounds.size.width - 58, 120, 44, 44);
    b.layer.cornerRadius = 22;
    b.backgroundColor = [UIColor colorWithWhite:0.17 alpha:0.9];
    [b setTitle:@"AW" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [b addTarget:self action:@selector(azaTap) forControlEvents:UIControlEventTouchUpInside];
    // Se puede arrastrar a donde no estorbe; se guarda el lugar
    NSString *spot = [[NSUserDefaults standardUserDefaults] stringForKey:@"aza_aw_spot"];
    CGPoint p = spot ? CGPointFromString(spot) : CGPointZero;
    if (p.x > 0 && p.y > 0) b.center = CGPointMake(MIN(p.x, self.bounds.size.width - 25), MIN(p.y, self.bounds.size.height - 60));
    [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(azaDrag:)]];
    b.hidden = gFloatHidden;
    [self addSubview:b];
}
%new
- (void)azaDrag:(UIPanGestureRecognizer *)g {
    UIView *b = g.view;
    CGPoint d = [g translationInView:self];
    [g setTranslation:CGPointZero inView:self];
    CGSize s = self.bounds.size;
    CGPoint c = CGPointMake(MAX(25, MIN(b.center.x + d.x, s.width - 25)), MAX(70, MIN(b.center.y + d.y, s.height - 60)));
    b.center = c;
    if (g.state != UIGestureRecognizerStateEnded && g.state != UIGestureRecognizerStateCancelled) return;
    c.x = c.x < s.width / 2 ? 36 : s.width - 36;            // queda pegado a la orilla más cercana
    [UIView animateWithDuration:0.2 animations:^{ b.center = c; }];
    [[NSUserDefaults standardUserDefaults] setObject:NSStringFromCGPoint(c) forKey:@"aza_aw_spot"];
}
%new
- (void)azaTap { AZAOpenSettings(); }
%end

// ---------------------------------------------------------------------
// Entrada "AZAWhats" dentro de la pantalla de Ajustes
// ---------------------------------------------------------------------
@interface UIViewController (AZA)
- (void)azaOpenFromBanner;
@end

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        if (!AZAHasSettingsLabel(self.view)) return;      // solo la pantalla de Ajustes
        UIScrollView *sv = AZAFindScroll(self.view);
        if (!sv) return;
        if ([sv viewWithTag:kAZATag]) return;             // ya puesto

        CGFloat w = sv.bounds.size.width > 0 ? sv.bounds.size.width : self.view.bounds.size.width;

        // Tarjeta arriba del contenido, estilo WhatsApp con Liquid Glass
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, -54, w - 32, 48)];
        card.tag = kAZATag;
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.layer.cornerRadius = 12;
        card.clipsToBounds = YES;

        UIBlurEffect *fx = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:fx];
        blur.frame = card.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.userInteractionEnabled = NO;
        [card addSubview:blur];

        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3"]];
        icon.tintColor = [UIColor labelColor];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.frame = CGRectMake(16, 14, 20, 20);
        [card addSubview:icon];

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(48, 0, w - 48 - 40, 48)];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        label.text = @"AZAWhats";
        label.textColor = [UIColor labelColor];
        label.font = [UIFont systemFontOfSize:17];
        [card addSubview:label];

        UIImageView *chev = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        chev.tintColor = [UIColor tertiaryLabelColor];
        chev.contentMode = UIViewContentModeScaleAspectFit;
        chev.frame = CGRectMake(w - 32 - 26, 17, 12, 14);
        chev.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [card addSubview:chev];

        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = card.bounds;
        btn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [btn addTarget:self action:@selector(azaOpenFromBanner) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:btn];

        [sv addSubview:card];
        // Hacemos espacio arriba para que la tarjeta se vea
        UIEdgeInsets ins = sv.contentInset; ins.top += 60; sv.contentInset = ins;
    } @catch (__unused NSException *e) {}
}

%new
- (void)azaOpenFromBanner { AZAOpenSettings(); }

%end

// Valores por defecto: protección anti-detección activada de fábrica
%ctor {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ @"antidetect": @YES }];
}
