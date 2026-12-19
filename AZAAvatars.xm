#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas (estable de verdad) + destello
//  - Cuadra la foto/avatar por defecto y la MARCA; una vez marcada, la
//    propia foto se re-cuadra en cada redibujado (incluso al volver de
//    abrir la foto en grande, que antes la volvía redonda).
//  - NO toca el aro de estado (se mantiene, combinado con el tema).
//  - Si el contacto tiene ESTADO NUEVO, el cuadrito "destella".
// Llave "square_avatars" (ON de fábrica).
// =====================================================================

#define AZA_DEBUG_BORDER 0
#define AZA_UNSEEN_STATE 2   // suposición de "estado nuevo"; se ajusta si falla

static char kAZAMark;         // marca de "esto va cuadrado"

@interface WAChatSessionCell : UITableViewCell
@end

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

static void AZAApplySquare(UIView *v) {
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    CGFloat r = w * 0.22;
    if (v.layer.mask != nil) v.layer.mask = nil;
    if (v.layer.cornerRadius != r) v.layer.cornerRadius = r;
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
#if AZA_DEBUG_BORDER
    v.layer.borderWidth = 2.0;
    v.layer.borderColor = [UIColor systemPinkColor].CGColor;
#endif
}

// Cuadra y MARCA (para que se re-cuadre sola después).
static void AZASquareView(UIView *v) {
    if (![v isKindOfClass:[UIView class]]) return;
    AZAApplySquare(v);
    objc_setAssociatedObject(v, &kAZAMark, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL AZAIsAvatarCircle(UIView *v) {
    CGFloat w = v.bounds.size.width, h = v.bounds.size.height;
    CGFloat diff = w > h ? w - h : h - w;
    if (w < 24 || w > 110 || diff > 6) return NO;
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
        @try { v = [(id)cell valueForKey:key]; } @catch (__unused NSException *e) { v = nil; }
        if ([v isKindOfClass:[UIView class]]) {
            if (v != ring) AZASquareView((UIView *)v);
            if (!avatar) avatar = (UIView *)v;
        }
    }

    UIView *content = cell.contentView ?: cell;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if (x != ring && AZAIsAvatarCircle(x)) AZASquareView(x);
        for (UIView *sub in x.subviews) [stack addObject:sub];
    }

    BOOL unseen = NO;
    @try {
        id st = [(id)cell valueForKey:@"statusRingState"];
        if ([st isKindOfClass:[NSNumber class]]) unseen = ([st integerValue] == AZA_UNSEEN_STATE);
    } @catch (__unused NSException *e) {}
    AZASetFlash(avatar, unseen);
}

%hook WAChatSessionCell
- (void)layoutSubviews { %orig; AZASquareAll(self); }
- (void)layOutSubgroupStatusRingBadgeForPhotoFrame:(CGRect)frame isRightToLeft:(BOOL)rtl { %orig; AZASquareAll(self); }
- (void)updateSubgroupStatusRingCutout { %orig; AZASquareAll(self); }
- (void)updateSubgroupStatusRingBadge { %orig; AZASquareAll(self); }
- (void)didMoveToWindow { %orig; AZASquareAll(self); }
%end

// Cualquier foto YA MARCADA se re-cuadra sola en cada layout (incluso al
// volver de abrir la imagen en grande).
%hook UIImageView
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &kAZAMark) && AZASquareOn()) {
        AZAApplySquare(self);
    }
}
%end
