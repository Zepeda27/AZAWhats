#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas
// Hace que las fotos de perfil en la lista de chats se vean como
// cuadrados con esquinas redondeadas (estilo Messenger) en vez de
// círculos. Se engancha a la celda real WAChatSessionCell y a su
// photoView, reaplicando en cada layout (gana sobre el redondeo de WA).
// Controlado por la llave "square_avatars" (ON de fábrica).
// =====================================================================

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];  // encendido por defecto
}

static void AZASquareView(UIView *v) {
    if (!v) return;
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    v.layer.cornerRadius = w * 0.22;
    v.layer.masksToBounds = YES;
    // También cuadrar las image views cuadradas dentro (algunas versiones
    // redondean la imagen interior en vez del contenedor).
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:[UIImageView class]]) {
            CGFloat sw = s.bounds.size.width;
            if (sw >= 12 && fabs(sw - s.bounds.size.height) < 6) {
                s.layer.cornerRadius = sw * 0.22;
                s.layer.masksToBounds = YES;
            }
        }
    }
}

static void AZASquareCell(UIView *cell) {
    UIView *pv = nil;
    @try { pv = [cell valueForKey:@"photoView"]; } @catch (__unused NSException *e) {}
    if ([pv isKindOfClass:[UIView class]]) { AZASquareView(pv); return; }
    // Respaldo: buscar la UIImageView de avatar en la celda.
    UIView *content = [cell respondsToSelector:@selector(contentView)] ? [(id)cell contentView] : cell;
    UIImageView *best = nil; CGFloat bestArea = 0;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content ?: cell];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:[UIImageView class]]) {
            CGSize s = v.bounds.size;
            if (s.width >= 30 && s.width <= 90 && fabs(s.width - s.height) < 6) {
                CGFloat area = s.width * s.height;
                if (area > bestArea) { bestArea = area; best = (UIImageView *)v; }
            }
        }
        for (UIView *sub in v.subviews) [stack addObject:sub];
    }
    if (best) AZASquareView(best);
}

%hook WAChatSessionCell
- (void)layoutSubviews {
    %orig;
    if (!AZASquareOn()) return;
    AZASquareCell(self);
}
%end

%hook WACommunityChatSessionCell
- (void)layoutSubviews {
    %orig;
    if (!AZASquareOn()) return;
    AZASquareCell(self);
}
%end
