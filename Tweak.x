#import <UIKit/UIKit.h>
#import "AZASettingsController.h"
#import "AZATheme.h"

// =====================================================================
// AZAWhats — punto de entrada dentro de WhatsApp.
//
// BASE (funciona en cualquier versión): un botón flotante "AW" que abre
// el menú de AZAWhats. Es el acceso garantizado mientras conectamos el
// botón junto a "Chats" y la fila en Configuración (eso depende de las
// clases internas de tu versión de WhatsApp — se llena en la fase 2).
// =====================================================================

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

// Declaramos los métodos que agregamos a UIWindow para que el compilador los conozca.
@interface UIWindow (AZA)
- (void)azaAddFloatingButton;
- (void)azaButtonTapped;
- (void)azaPan:(UIPanGestureRecognizer *)g;
@end

static const NSInteger kAZATag = 990027;


%hook UIWindow

- (void)makeKeyAndVisible {
    %orig;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self azaAddFloatingButton];
        });
    });
}

%new
- (void)azaAddFloatingButton {
    if ([self viewWithTag:kAZATag]) return;

    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = kAZATag;
    b.frame = CGRectMake(self.bounds.size.width - 64,
                         self.bounds.size.height - 160, 48, 48);
    b.layer.cornerRadius = 24;
    // Look nativo: círculo gris como los botones de arriba de WhatsApp
    b.backgroundColor = [UIColor colorWithWhite:0.17 alpha:0.95];
    [b setTitle:@"AW" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [b addTarget:self action:@selector(azaButtonTapped) forControlEvents:UIControlEventTouchUpInside];

    // Fijo (sin arrastrar)
    [self addSubview:b];
}

%new
- (void)azaButtonTapped { AZAOpenSettings(); }

%end


// ---------------------------------------------------------------------
// Intento de integración nativa: agregar "AW" a la barra de la pantalla
// de Chats. Si en tu versión el título no se detecta así, lo ajustamos.
// ---------------------------------------------------------------------
@interface UIViewController (AZA)
- (void)azaOpenFromBar;
@end

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        NSString *t = self.navigationItem.title ?: self.title;
        if (![t isEqualToString:@"Chats"]) return;

        for (UIBarButtonItem *it in self.navigationItem.rightBarButtonItems) {
            if (it.tag == kAZATag) return; // ya está
        }
        UIBarButtonItem *aw = [[UIBarButtonItem alloc] initWithTitle:@"AW"
            style:UIBarButtonItemStylePlain target:self action:@selector(azaOpenFromBar)];
        aw.tag = kAZATag;
        NSMutableArray *items = [self.navigationItem.rightBarButtonItems mutableCopy] ?: [NSMutableArray array];
        [items addObject:aw];
        self.navigationItem.rightBarButtonItems = items;
    } @catch (__unused NSException *e) {}
}

%new
- (void)azaOpenFromBar { AZAOpenSettings(); }

%end


// ---------------------------------------------------------------------
// FASE 2 (por versión de WhatsApp): aquí van los %hook a las clases
// internas de WhatsApp para:
//   - Agregar la fila "AZAWhats" en Configuración.
//   - Agregar el botón rápido junto al título "Chats".
//   - Conectar cada función (ocultar escribiendo, visto, etc.).
// Se completan con el volcado de headers de tu WhatsApp 26.44.74.
// ---------------------------------------------------------------------
