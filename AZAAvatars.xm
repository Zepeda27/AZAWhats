#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Fotos cuadradas, interceptando el redondeo en la RAÍZ.
//  - Marcamos la capa (layer) de la foto. Cuando WhatsApp intente
//    ponerle cornerRadius redondo o una máscara circular, lo forzamos
//    a cuadrado. Así no hay forma de que vuelva a redondo.
//  - NO toca el aro de estado.
//  - Destello en estado nuevo.
//  - BORDE ROSADO de diagnóstico ENCENDIDO (para confirmar que llega).
// Llave "square_avatars" (ON de fábrica).
// =====================================================================

#define AZA_DEBUG_BORDER 0      // <-- diagnóstico: 1 = con borde rosado
#define AZA_UNSEEN_STATE 2

static char kAZALayerMark;      // marca en la CAPA (layer) de la foto

@interface WAChatSessionCell : UITableViewCell
@end

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

// Registrar el default ON para que el switch del menú aparezca encendido
// (sin esto el botón se veía apagado aunque los avatares estaban cuadrados).
%ctor {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{@"square_avatars": @YES}];
}

static void AZAApplySquare(UIView *v) {
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    CGFloat r = w * 0.22;
    // Marcar la capa para interceptar futuros redondeos.
    objc_setAssociatedObject(v.layer, &kAZALayerMark, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (v.layer.mask != nil) v.layer.mask = nil;
    v.layer.cornerRadius = r;
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
#if AZA_DEBUG_BORDER
    v.layer.borderWidth = 2.0;
    v.layer.borderColor = [UIColor systemPinkColor].CGColor;
#endif
}

static CGFloat gBiggest = 110;        // la de la pantalla "Tú" es más grande
static BOOL AZAIsAvatarCircle(UIView *v) {
    CGFloat w = v.bounds.size.width, h = v.bounds.size.height;
    CGFloat diff = w > h ? w - h : h - w;
    if (w < 24 || w > gBiggest || diff > 6) return NO;
    if ([v isKindOfClass:[UIImageView class]]) return YES;
    if (v.layer.mask != nil) return YES;
    if (v.layer.cornerRadius >= w * 0.4) return YES;
    return NO;
}

static void AZASetFlash(UIView *v, BOOL on) {
    if (!v) return;
    if (on) {
        if ([v.layer animationForKey:@"azaFlash"]) return;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1.0; a.toValue = @0.45;
        a.duration = 0.65; a.autoreverses = YES; a.repeatCount = HUGE_VALF;
        [v.layer addAnimation:a forKey:@"azaFlash"];
    } else {
        [v.layer removeAnimationForKey:@"azaFlash"];
    }
}

static void AZASquareAll(UITableViewCell *cell) {
    if (!AZASquareOn()) return;

    id ring = nil;
    @try { ring = [(id)cell valueForKey:@"subgroupStatusRingView"]; } @catch (__unused NSException *e) {}

    UIView *avatar = nil;
    for (NSString *key in @[@"imageViewContactPicture", @"photoView", @"imageViewContainer"]) {
        id v = nil;
        if ([key isEqualToString:@"imageViewContactPicture"]) {
            // Leer la variable: el método crea una foto vacía (y quita la de las comunidades)
            Ivar iv = class_getInstanceVariable(object_getClass(cell), "_imageViewContactPicture");
            v = iv ? object_getIvar(cell, iv) : nil;
        } else {
            @try { v = [(id)cell valueForKey:key]; } @catch (__unused NSException *e) { v = nil; }
        }
        if ([v isKindOfClass:[UIView class]]) {
            if (v != ring) AZAApplySquare((UIView *)v);
            if (!avatar) avatar = (UIView *)v;
        }
    }

    UIView *content = cell.contentView ?: cell;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if (x != ring && AZAIsAvatarCircle(x)) AZAApplySquare(x);
        for (UIView *sub in x.subviews) [stack addObject:sub];
    }

    BOOL unseen = NO;
    @try {
        id st = [(id)cell valueForKey:@"statusRingState"];
        if ([st isKindOfClass:[NSNumber class]]) unseen = ([st integerValue] == AZA_UNSEEN_STATE);
    } @catch (__unused NSException *e) {}
    AZASetFlash(avatar, unseen);
}

// Una sola foto (la pestaña Llamadas la usa desde AZAOnline.xm)
extern "C" void AZASquarePhoto(UIView *photo) {
    if (!AZASquareOn()) return;
    AZAApplySquare(photo);
    NSMutableArray<UIView *> *stack = [photo.subviews mutableCopy];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if (AZAIsAvatarCircle(x)) AZAApplySquare(x);
        [stack addObjectsFromArray:x.subviews];
    }
}

extern "C" void AZASquareBig(UIView *photo) {
    gBiggest = 220;
    AZASquarePhoto(photo);
    gBiggest = 110;
}

%hook WAChatSessionCell
- (void)layoutSubviews { %orig; AZASquareAll(self); }
- (void)layOutSubgroupStatusRingBadgeForPhotoFrame:(CGRect)frame isRightToLeft:(BOOL)rtl { %orig; AZASquareAll(self); }
- (void)updateSubgroupStatusRingCutout { %orig; AZASquareAll(self); }
- (void)updateSubgroupStatusRingBadge { %orig; AZASquareAll(self); }
- (void)didMoveToWindow { %orig; AZASquareAll(self); }
%end

// ---- Interceptar el redondeo en la RAÍZ (capa marcada) ----
%hook CALayer

- (void)setCornerRadius:(CGFloat)radius {
    if (AZASquareOn() && objc_getAssociatedObject(self, &kAZALayerMark)) {
        CGFloat w = self.bounds.size.width;
        if (w >= 12) { %orig(w * 0.22); return; }
    }
    %orig;
}

- (void)setMask:(CALayer *)mask {
    // Evitar la máscara circular en la foto marcada (solo si el toggle está ON).
    if (AZASquareOn() && mask && objc_getAssociatedObject(self, &kAZALayerMark)) { %orig(nil); return; }
    %orig;
}

%end
