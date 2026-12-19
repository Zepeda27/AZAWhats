#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas (estable) + destello de estado
//  - Cuadra la foto/el avatar por defecto en VARIOS momentos para que
//    NO se vuelva redondo (ni al volver de un chat/estado).
//  - NO toca el aro de estado (se mantiene, combinado con el tema).
//  - Si el contacto tiene ESTADO NUEVO, el cuadrito "destella" (parpadea).
// Llave "square_avatars" (ON de fábrica).
// =====================================================================

#define AZA_DEBUG_BORDER 0

// Valor de statusRingState que tomamos como "estado NUEVO/no visto".
// (Es una primera suposición; si parpadean los chats equivocados, se cambia.)
#define AZA_UNSEEN_STATE 2

@interface WAChatSessionCell : UITableViewCell
@end

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

// Cuadra una vista (foto o avatar por defecto). NO se usa en el aro.
static void AZASquareView(UIView *v) {
    if (![v isKindOfClass:[UIView class]]) return;
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    v.layer.mask = nil;                 // quitar máscara circular (cutout)
    v.layer.cornerRadius = w * 0.22;
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
#if AZA_DEBUG_BORDER
    v.layer.borderWidth = 2.0;
    v.layer.borderColor = [UIColor systemPinkColor].CGColor;
#endif
}

// ¿Es la foto/avatar (círculo tamaño-avatar)? — el aro NO entra aquí.
static BOOL AZAIsAvatarCircle(UIView *v) {
    CGFloat w = v.bounds.size.width, h = v.bounds.size.height;
    CGFloat diff = w > h ? w - h : h - w;
    if (w < 24 || w > 110 || diff > 6) return NO;
    if ([v isKindOfClass:[UIImageView class]]) return YES;   // foto o icono por defecto
    if (v.layer.mask != nil) return YES;                     // círculo por máscara
    if (v.layer.cornerRadius >= w * 0.4) return YES;         // círculo por cornerRadius
    return NO;                                               // (bordes = aro: se respeta)
}

// Enciende/apaga el destello en el avatar.
static void AZASetFlash(UIView *v, BOOL on) {
    if (!v) return;
    if (on) {
        if ([v.layer animationForKey:@"azaFlash"]) return;   // ya está parpadeando
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1.0;
        a.toValue = @0.45;
        a.duration = 0.65;
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        [v.layer addAnimation:a forKey:@"azaFlash"];
    } else {
        [v.layer removeAnimationForKey:@"azaFlash"];
    }
}

static void AZASquareAll(UITableViewCell *cell) {
    if (!AZASquareOn()) return;

    // Vista del aro: la EXCLUIMOS del cuadrado (se mantiene redonda/tema).
    id ring = nil;
    @try { ring = [(id)cell valueForKey:@"subgroupStatusRingView"]; } @catch (__unused NSException *e) {}

    // Cuadrar las vistas conocidas de la foto.
    UIView *avatar = nil;
    for (NSString *key in @[@"imageViewContactPicture", @"photoView", @"imageViewContainer"]) {
        id v = nil;
        @try { v = [(id)cell valueForKey:key]; } @catch (__unused NSException *e) { v = nil; }
        if ([v isKindOfClass:[UIView class]]) {
            if (v != ring) AZASquareView((UIView *)v);
            if (!avatar) avatar = (UIView *)v;
        }
    }

    // Barrido: foto + avatar por defecto (excluyendo el aro).
    UIView *content = cell.contentView ?: cell;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if (x != ring && AZAIsAvatarCircle(x)) AZASquareView(x);
        for (UIView *sub in x.subviews) [stack addObject:sub];
    }

    // Destello si el contacto tiene estado NUEVO.
    BOOL unseen = NO;
    @try {
        id st = [(id)cell valueForKey:@"statusRingState"];
        if ([st isKindOfClass:[NSNumber class]]) unseen = ([st integerValue] == AZA_UNSEEN_STATE);
    } @catch (__unused NSException *e) {}
    AZASetFlash(avatar, unseen);
}

%hook WAChatSessionCell

- (void)layoutSubviews {
    %orig;
    AZASquareAll(self);
}

- (void)layOutSubgroupStatusRingBadgeForPhotoFrame:(CGRect)frame isRightToLeft:(BOOL)rtl {
    %orig;
    AZASquareAll(self);
}

// Este vuelve a poner máscara circular a la foto → re-cuadramos después.
- (void)updateSubgroupStatusRingCutout {
    %orig;
    AZASquareAll(self);
}

- (void)updateSubgroupStatusRingBadge {
    %orig;
    AZASquareAll(self);
}

// Al reaparecer la celda (volver de un chat/estado).
- (void)didMoveToWindow {
    %orig;
    AZASquareAll(self);
}

%end
