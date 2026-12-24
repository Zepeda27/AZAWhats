#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ocultar Meta AI (hide_metaai)
// El botón flotante de Meta AI en la lista de chats es WAAIFloatingActionButton (un UIButton).
// Cuando el interruptor está puesto, lo dejamos oculto: forzamos hidden=YES en su layout y
// bloqueamos setHidden: para que el propio WhatsApp no lo vuelva a mostrar al hacer scroll.
// Apagado por defecto: quien no lo use ve su Meta AI de siempre.
// (clase revisada en WhatsApp 26.49.75)
// =====================================================================

// Oculta/muestra al instante los botones que ya están en pantalla, sin reabrir
static void AZAApplyMetaAI(void) {
    Class fab = objc_getClass("WAAIFloatingActionButton");
    if (!fab) return;
    BOOL hide = AZAPrefOn(@"hide_metaai");
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if ([v isKindOfClass:fab]) v.hidden = hide;
                [stack addObjectsFromArray:v.subviews];
            }
        }
    }
}

%hook WAAIFloatingActionButton
- (void)didMoveToWindow { %orig; if (AZAPrefOn(@"hide_metaai")) [(UIView *)self setHidden:YES]; }
- (void)layoutSubviews { %orig; if (AZAPrefOn(@"hide_metaai")) [(UIView *)self setHidden:YES]; }
- (void)setHidden:(BOOL)h { %orig(AZAPrefOn(@"hide_metaai") ? YES : h); }
%end

%ctor {
    [[NSNotificationCenter defaultCenter] addObserverForName:kAZAPrefChanged object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"hide_metaai"]) AZAApplyMetaAI();
    }];
}
