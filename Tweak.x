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

// --- Acceso garantizado: botón AW (por si la entrada en Ajustes no engancha) ---
@interface UIWindow (AZA)
- (void)azaAddButton;
- (void)azaTap;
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
    [self addSubview:b];
}
%new
- (void)azaTap { AZAOpenSettings(); }
%end


@interface UIViewController (AZA)
- (void)azaOpenFromBanner;
@end

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        UITableView *tv = AZAFindTableView(self.view);
        if (!tv) return;

        // ¿Es la pantalla principal de Ajustes? La reconocemos por sus filas,
        // no por el nombre interno (así funciona en cualquier versión).
        BOOL isSettings = NO;
        for (UITableViewCell *c in tv.visibleCells) {
            NSString *t = c.textLabel.text ?: @"";
            if ([t isEqualToString:@"Destacados"] || [t isEqualToString:@"Starred"] ||
                [t isEqualToString:@"Historial de chat"] || [t isEqualToString:@"Chat history"] ||
                [t isEqualToString:@"Listas"] || [t isEqualToString:@"Lists"] ||
                [t isEqualToString:@"Cuenta"] || [t isEqualToString:@"Account"]) {
                isSettings = YES; break;
            }
        }
        if (!isSettings) return;
        if (tv.tableHeaderView) return;  // ya puesto o header propio de WhatsApp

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
