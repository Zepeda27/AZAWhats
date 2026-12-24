#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ocultar Meta AI (hide_metaai)
// El botón flotante de Meta AI en los chats no es solo un UIButton: lo arma un
// controlador (FloatingActionButtonViewController) cuya vista (FloatingActionButtonLayoutView)
// contiene la burbuja (FloatingActionButtonView) y el botón (WAAIFloatingActionButton).
// Esconder solo el botón no basta. Aquí escondemos la vista del controlador y, por si acaso,
// cada una de esas vistas en su layout. Apagado por defecto.
// (clases revisadas en WhatsApp 26.49.75)
// =====================================================================

static BOOL On(void) { return AZAPrefOn(@"hide_metaai"); }
static void Hide(UIView *v) { if (v && [v isKindOfClass:UIView.class] && !v.hidden) v.hidden = YES; }

// --- layoutSubviews de las vistas del FAB (varias clases, un solo IMP) ---
#define MAXH 8
static Class gCls[MAXH]; static IMP gOrig[MAXH]; static int gN = 0;
static void nLay(id self, SEL _cmd) {
    Class c = object_getClass(self);
    void (*orig)(id, SEL) = NULL;
    for (int i = 0; i < gN; i++) if (gCls[i] == c) { orig = (void (*)(id, SEL))gOrig[i]; break; }
    if (orig) orig(self, _cmd);
    if (On()) {
        static dispatch_once_t once; dispatch_once(&once, ^{ AZALog(@"🅰️ Meta AI: ocultando (%@)", NSStringFromClass(c)); });
        Hide((UIView *)self);
    }
}
static void HookLay(const char *name) {
    Class c = objc_getClass(name);
    if (!c) { AZALog(@"🅰️ Meta AI: falta clase %s", name); return; }
    Method m = class_getInstanceMethod(c, @selector(layoutSubviews));
    if (!m || gN >= MAXH) return;
    gCls[gN] = c; gOrig[gN] = method_getImplementation(m); gN++;
    if (!class_addMethod(c, @selector(layoutSubviews), (IMP)nLay, "v16@0:8"))
        method_setImplementation(m, (IMP)nLay);
}

// --- viewDidLoad del controlador: esconder toda su vista ---
static void (*oVDL)(id, SEL);
static void nVDL(id self, SEL _cmd) {
    oVDL(self, _cmd);
    if (On() && [self isKindOfClass:UIViewController.class]) Hide(((UIViewController *)self).view);
}

// Esconde/muestra al instante lo que ya está en pantalla (todas las ventanas)
static void AZAApplyMetaAI(void) {
    BOOL hide = On();
    Class fab = objc_getClass("WAAIFloatingActionButton");
    Class view = objc_getClass("_TtC24WAAIFloatingActionButton24FloatingActionButtonView");
    Class lay  = objc_getClass("_TtC24WAAIFloatingActionButton30FloatingActionButtonLayoutView");
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if ((fab && [v isKindOfClass:fab]) || (view && [v isKindOfClass:view]) || (lay && [v isKindOfClass:lay]))
                    v.hidden = hide;
                [stack addObjectsFromArray:v.subviews];
            }
        }
    }
}

%ctor {
    // Esconder la vista completa del controlador (lo más robusto)
    Class vc = objc_getClass("_TtC24WAAIFloatingActionButton34FloatingActionButtonViewController");
    if (vc) {
        Method m = class_getInstanceMethod(vc, @selector(viewDidLoad));
        if (m) { oVDL = (void (*)(id, SEL))method_getImplementation(m);
            if (!class_addMethod(vc, @selector(viewDidLoad), (IMP)nVDL, "v16@0:8")) method_setImplementation(m, (IMP)nVDL); }
    } else AZALog(@"🅰️ Meta AI: falta el controlador");
    // Re-forzar en el layout de cada vista del FAB
    HookLay("_TtC24WAAIFloatingActionButton30FloatingActionButtonLayoutView");
    HookLay("_TtC24WAAIFloatingActionButton24FloatingActionButtonView");
    HookLay("WAAIFloatingActionButton");
    AZALog(@"🅰️ Meta AI: cargado vc=%d vistas=%d (hide_metaai=%d)", vc != nil, gN, On());

    [[NSNotificationCenter defaultCenter] addObserverForName:kAZAPrefChanged object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"hide_metaai"]) AZAApplyMetaAI();
    }];
}
