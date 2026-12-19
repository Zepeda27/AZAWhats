#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas (versión fija, sin parpadeo)
// Cuadra en VARIOS momentos para ganarle al re-redondeo async de WA:
//   - layoutSubviews
//   - layOutSubgroupStatusRingBadgeForPhotoFrame: (cuando coloca el aro)
// Cuadra: imageViewContactPicture (avatar real), su contenedor, la
// photoView, el avatar por defecto y el aro de estado.
// Llave "square_avatars" (ON de fábrica).
// =====================================================================

#define AZA_DEBUG_BORDER 0

@interface WAChatSessionCell : UITableViewCell
@end

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];
}

static void AZASquareView(UIView *v) {
    if (![v isKindOfClass:[UIView class]]) return;
    CGFloat w = v.bounds.size.width;
    if (w < 12) return;
    v.layer.mask = nil;
    v.layer.cornerRadius = w * 0.22;
    v.layer.masksToBounds = YES;
    v.clipsToBounds = YES;
#if AZA_DEBUG_BORDER
    v.layer.borderWidth = 2.0;
    v.layer.borderColor = [UIColor systemPinkColor].CGColor;
#endif
}

static BOOL AZALooksCircular(UIView *v) {
    CGFloat w = v.bounds.size.width, h = v.bounds.size.height;
    CGFloat diff = w > h ? w - h : h - w;
    if (w < 24 || w > 110 || diff > 6) return NO;
    if ([v isKindOfClass:[UIImageView class]]) return YES;
    CALayer *l = v.layer;
    if (l.mask != nil) return YES;
    if (l.cornerRadius >= w * 0.4) return YES;
    if (l.borderWidth > 0) return YES;
    return NO;
}

static void AZASquareAll(UITableViewCell *cell) {
    if (!AZASquareOn()) return;

    // Vistas conocidas por nombre (las más confiables).
    for (NSString *key in @[@"imageViewContactPicture", @"photoView", @"imageViewContainer"]) {
        id v = nil;
        @try { v = [(id)cell valueForKey:key]; } @catch (__unused NSException *e) { v = nil; }
        if ([v isKindOfClass:[UIView class]]) AZASquareView((UIView *)v);
    }

    // Barrido: avatar por defecto + aro de estado + cualquier círculo avatar.
    UIView *content = cell.contentView ?: cell;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) {
        UIView *x = stack.lastObject; [stack removeLastObject];
        if (AZALooksCircular(x)) AZASquareView(x);
        for (UIView *sub in x.subviews) [stack addObject:sub];
    }
}

%hook WAChatSessionCell

- (void)layoutSubviews {
    %orig;
    AZASquareAll(self);
}

// Se llama cuando WhatsApp coloca la foto + el aro de estado.
- (void)layOutSubgroupStatusRingBadgeForPhotoFrame:(CGRect)frame isRightToLeft:(BOOL)rtl {
    %orig;
    AZASquareAll(self);
}

%end
