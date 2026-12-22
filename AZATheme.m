#import "AZATheme.h"

static NSString *const kLangKey = @"azawhats_language";

@implementation AZATheme

+ (UIColor *)gold {
    // Dorado AZA
    return [UIColor colorWithRed:0.78 green:0.63 blue:0.20 alpha:1.0]; // #C8A032
}

+ (UIColor *)accent {
    // Seguir el tema de WhatsApp: tomamos el tintColor de la ventana principal.
    @try {
        UIWindow *w = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) {
                for (UIWindow *win in ((UIWindowScene *)s).windows) {
                    if (win.isKeyWindow) { w = win; break; }
                }
            }
        }
        UIColor *tint = w.tintColor;
        if (tint) return tint;
    } @catch (__unused NSException *e) {}
    return [self gold];
}

static UIColor *AZADyn(CGFloat dark, UIColor *light) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:dark / 255.0 alpha:1.0] : light;
    }];
}

// Grises medidos en la app (modo oscuro); en modo claro, los del sistema.
+ (UIColor *)background { return AZADyn(10, [UIColor systemGroupedBackgroundColor]); }
+ (UIColor *)card       { return AZADyn(23, [UIColor whiteColor]); }
+ (UIColor *)separator  { return AZADyn(46, [UIColor separatorColor]); }
+ (UIColor *)chevron    { return AZADyn(148, [UIColor systemGrayColor]); }

+ (void)styleTable:(UITableView *)table {
    table.backgroundColor = [self background];
    table.separatorColor = [self separator];
}

+ (NSString *)language {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kLangKey];
    if (saved.length) return saved;
    NSString *sys = [[NSLocale preferredLanguages].firstObject lowercaseString] ?: @"es";
    return [sys hasPrefix:@"en"] ? @"en" : @"es";
}

+ (void)setLanguage:(NSString *)lang {
    [[NSUserDefaults standardUserDefaults] setObject:lang forKey:kLangKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSString *)t:(NSString *)es en:(NSString *)en {
    return [[self language] isEqualToString:@"en"] ? en : es;
}

@end
