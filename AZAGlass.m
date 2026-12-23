#import "AZAGlass.h"

UIImage *AZAGlassFrame(CGSize size, CGFloat R, CGFloat L) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSString *key = [NSString stringWithFormat:@"%.1fx%.1f-%.1f-%.1f", size.width, size.height, R, L];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;
    CGFloat w = size.width, h = size.height;
    if (w < 8 || h < 8) return nil;
    UIBezierPath *(^path)(CGFloat) = ^UIBezierPath *(CGFloat in) {
        return [UIBezierPath bezierPathWithRoundedRect:CGRectMake(in, in, w - 2 * in, h - 2 * in) cornerRadius:MAX(1, R - in)];
    };
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *r) {
        CGContextRef c = r.CGContext;
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        void (^shine)(CGFloat, CGFloat, NSArray *) = ^(CGFloat in, CGFloat line, NSArray *white) {
            CGContextSaveGState(c);
            CGContextAddPath(c, path(in).CGPath);
            CGContextSetLineWidth(c, line);
            CGContextReplacePathWithStrokedPath(c);
            CGContextClip(c);
            NSMutableArray *colors = [NSMutableArray array];
            CGFloat at[4] = {0};
            for (NSUInteger i = 0; i < white.count; i++) {
                at[i] = [white[i][0] doubleValue];
                [colors addObject:(id)[UIColor colorWithRed:1 green:1 blue:1 alpha:[white[i][1] doubleValue]].CGColor];
            }
            CGGradientRef g = CGGradientCreateWithColors(rgb, (__bridge CFArrayRef)colors, at);
            CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(w, h), 0);
            CGGradientRelease(g);
            CGContextRestoreGState(c);
        };
        void (^dark)(CGFloat, CGFloat, CGFloat) = ^(CGFloat in, CGFloat line, CGFloat a) {
            UIBezierPath *p = path(in);
            p.lineWidth = line;
            [[UIColor colorWithWhite:0 alpha:a] setStroke];
            [p stroke];
        };
        dark(L / 2, L, 0.16);                                                                    // para que se note en fotos blancas
        shine(L / 2, L, @[@[@0, @0.62], @[@0.35, @0.26], @[@0.65, @0.20], @[@1, @0.46]]);       // cuerpo
        shine(0.5, 1, @[@[@0, @1], @[@0.3, @0.45], @[@0.7, @0.25], @[@1, @0.85]]);              // brillo de afuera
        shine(L, 0.75, @[@[@0, @0.35], @[@0.5, @0.25], @[@1, @0.75]]);                          // filo de adentro
        dark(L + 0.75, 0.75, 0.22);
        CGColorSpaceRelease(rgb);
    }];
    if (img) [cache setObject:img forKey:key];
    return img;
}
