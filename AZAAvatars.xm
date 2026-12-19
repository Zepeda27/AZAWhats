#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas
// Engancha la celda real WAChatSessionCell y su photoView, y reaplica
// el redondeo cuadrado en cada layout (gana sobre el círculo de WA).
// Controlado por la llave "square_avatars" (ON de fábrica).
// =====================================================================

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

static void AZASquare(UIView *v) {
    if (![v isKindOfClass:[UIView class]]) return;
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    v.layer.cornerRadius = w * 0.22;
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
    // Por si el círculo está aplicado en una image view interior.
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:[UIImageView class]]) {
            CGFloat sw = s.bounds.size.width;
            CGFloat sh = s.bounds.size.height;
            CGFloat diff = sw > sh ? sw - sh : sh - sw;
            if (sw >= 12 && diff < 6) {
                s.layer.cornerRadius = sw * 0.22;
                s.layer.masksToBounds = YES;
            }
        }
    }
}

%hook WAChatSessionCell
- (void)layoutSubviews {
    %orig;
    if (!AZASquareOn()) return;
    id pv = nil;
    @try { pv = [(id)self valueForKey:@"photoView"]; } @catch (__unused NSException *e) { pv = nil; }
    AZASquare((UIView *)pv);
}
%end
