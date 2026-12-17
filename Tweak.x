#import <UIKit/UIKit.h>
#import "AZASettingsController.h"
#import "AZATheme.h"

// =====================================================================
// AZAWhats — entrada dentro de los Ajustes de WhatsApp.
// Detecta la pantalla de Ajustes (su clase contiene "settings") y mete
// una entrada "AZAWhats" arriba de la lista. Ya NO hay botón flotante.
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

static void AZAOpenSettings(void) {
    AZASettingsController *s = [AZASettingsController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:s];
    s.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
            target:nav action:@selector(dismissAZA)];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [AZATopViewController() presentViewController:nav animated:YES completion:nil];
}

@interface UINavigationController (AZA)
- (void)dismissAZA;
@end
@implementation UINavigationController (AZA)
- (void)dismissAZA { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

// Busca la primera UITableView dentro de una vista
static UITableView *AZAFindTableView(UIView *v) {
    if ([v isKindOfClass:UITableView.class]) return (UITableView *)v;
    for (UIView *s in v.subviews) {
        UITableView *t = AZAFindTableView(s);
        if (t) return t;
    }
    return nil;
}

@interface UIViewController (AZA)
- (void)azaOpenFromBanner;
@end

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        NSString *cls = [NSStringFromClass([self class]) lowercaseString];
        if (![cls containsString:@"settings"]) return;   // solo pantallas de ajustes

        UITableView *tv = AZAFindTableView(self.view);
        if (!tv) return;
        if (tv.tableHeaderView) return;  // no pisar un header que ya exista / ya puesto

        CGFloat w = tv.bounds.size.width > 0 ? tv.bounds.size.width : self.view.bounds.size.width;
        UIView *banner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 60)];
        banner.tag = kAZATag;

        // Tarjeta estilo WhatsApp (inset) con efecto Liquid Glass (translúcido)
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 6, w - 32, 48)];
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        card.layer.cornerRadius = 12;
        card.clipsToBounds = YES;

        UIBlurEffect *fx = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:fx];
        blur.frame = card.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.userInteractionEnabled = NO;
        [card addSubview:blur];

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, w - 32 - 44, 48)];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        label.text = @"AZAWhats";
        label.textColor = [UIColor labelColor];     // color nativo, no dorado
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

        [banner addSubview:card];
        tv.tableHeaderView = banner;
    } @catch (__unused NSException *e) {}
}

%new
- (void)azaOpenFromBanner { AZAOpenSettings(); }

%end

// Valores por defecto: protección anti-detección activada de fábrica
%ctor {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ @"antidetect": @YES }];
}
