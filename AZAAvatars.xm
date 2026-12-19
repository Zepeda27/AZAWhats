#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas
// Engancha WAChatSessionCell y cuadra su photoView (UIImageView) en cada
// layout. Quita la máscara circular (si la hay) y aplica esquinas
// redondeadas. Borde rosado TEMPORAL = diagnóstico para confirmar que
// agarramos la vista correcta.
// Controlado por la llave "square_avatars" (ON de fábrica).
// =====================================================================

// Poné esto en NO cuando ya confirmemos que funciona, para quitar el borde.
#define AZA_DEBUG_BORDER 1

// Declarar la clase como celda para que el compilador conozca contentView, etc.
@interface WAChatSessionCell : UITableViewCell
@end

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

static void AZASquareOne(UIView *v) {
    if (![v isKindOfClass:[UIView class]]) return;
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    v.layer.mask = nil;                      // quitar máscara circular si existe
    v.layer.cornerRadius = w * 0.22;         // cuadrado redondeado
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
#if AZA_DEBUG_BORDER
    v.layer.borderWidth = 2.0;
    v.layer.borderColor = [UIColor systemPinkColor].CGColor;
#endif
}

%hook WAChatSessionCell
- (void)layoutSubviews {
    %orig;
    if (!AZASquareOn()) return;

    // 1) La photoView oficial de la celda.
    id pv = nil;
    @try { pv = [(id)self valueForKey:@"photoView"]; } @catch (__unused NSException *e) { pv = nil; }
    if ([pv isKindOfClass:[UIView class]]) AZASquareOne((UIView *)pv);

    // 2) Respaldo: cualquier UIImageView cuadrada de tamaño de avatar en la celda.
    UIView *content = self.contentView ?: self;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if ([x isKindOfClass:[UIImageView class]]) {
            CGFloat w = x.bounds.size.width, h = x.bounds.size.height;
            CGFloat diff = w > h ? w - h : h - w;
            if (w >= 30 && w <= 90 && diff < 6) AZASquareOne(x);
        }
        for (UIView *sub in x.subviews) [stack addObject:sub];
    }
}
%end
