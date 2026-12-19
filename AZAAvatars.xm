#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Fotos de chats cuadraditas
// Hace que las fotos de perfil en la lista de chats se vean como
// cuadrados con esquinas redondeadas (estilo Messenger) en vez de
// círculos. Controlado por la llave "square_avatars" (ON de fábrica).
// =====================================================================

static BOOL AZASquareOn(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"square_avatars"];
    return (v == nil) ? YES : [v boolValue];  // encendido por defecto
}

// Busca la foto de perfil (la UIImageView cuadrada más grande de la celda)
static UIImageView *AZAAvatarIn(UIView *root) {
    UIImageView *best = nil; CGFloat bestArea = 0;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:[UIImageView class]]) {
            CGSize s = v.bounds.size;
            // Cuadrada-ish y de tamaño de avatar (no iconitos chicos)
            if (s.width >= 30 && s.width <= 90 && fabs(s.width - s.height) < 6) {
                CGFloat area = s.width * s.height;
                if (area > bestArea) { bestArea = area; best = (UIImageView *)v; }
            }
        }
        for (UIView *sub in v.subviews) [stack addObject:sub];
    }
    return best;
}

static void AZAMakeSquare(UIView *cell) {
    UIView *content = cell;
    if ([cell respondsToSelector:@selector(contentView)]) {
        UIView *cv = [(id)cell contentView];
        if (cv) content = cv;
    }
    UIImageView *av = AZAAvatarIn(content);
    if (!av) return;
    av.layer.cornerRadius = av.bounds.size.width * 0.22;  // cuadrado redondeado
    av.layer.masksToBounds = YES;
    av.clipsToBounds = YES;
    // Si el padre recorta en círculo, también lo ajustamos.
    UIView *sup = av.superview;
    if (sup && fabs(sup.bounds.size.width - av.bounds.size.width) < 8 &&
        sup.layer.cornerRadius > av.bounds.size.width * 0.4) {
        sup.layer.cornerRadius = av.bounds.size.width * 0.22;
    }
}

%hook WAChatListViewController

- (void)configureCell:(id)cell forChatSession:(id)cs {
    %orig;
    if (!AZASquareOn()) return;
    if (![cell isKindOfClass:[UIView class]]) return;
    UIView *c = (UIView *)cell;
    AZAMakeSquare(c);
    // Reaplicar después de que WhatsApp termine su layout (gana nuestro radio).
    dispatch_async(dispatch_get_main_queue(), ^{ AZAMakeSquare(c); });
}

%end
