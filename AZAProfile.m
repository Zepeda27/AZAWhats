#import "AZAProfile.h"
#import "AZAGlass.h"
#import "AZATheme.h"
#import "AZAVersion.h"
#import "AZALog.h"

// Los datos salen de lo que WhatsApp ya tiene en el teléfono; no se guardan ni se mandan a ningún lado.
// (revisado en WhatsApp 26.49.75)
@interface NSObject (AZAProfile)
- (id)userContext;
- (id)preferences;
- (NSString *)fullUserName;
- (NSString *)currentStatusText;
- (id)accountProvider;
- (NSString *)phoneNumber;
- (NSString *)selfCountryCallingCode;
- (id)profilePictureManager;
- (UIImage *)myProfilePictureReturningFullsizeImageAvailability:(BOOL *)full;
- (UIImage *)myProfilePictureThumbnail;
- (id)resolveEvolveAboutDataManagerProviding;
- (NSString *)textStatusText;
- (NSString *)textStatusEmoji;
@end

static id AZAAsk(id o, SEL s) {
    if (![o respondsToSelector:s]) return nil;
    @try {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        return [o performSelector:s];
        #pragma clang diagnostic pop
    } @catch (__unused NSException *e) { return nil; }
}
static NSString *AZAString(id o, SEL s) {
    NSString *v = AZAAsk(o, s);
    if (![v isKindOfClass:NSString.class]) return nil;
    v = [v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return v.length ? v : nil;
}
static id AZAContext(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            NSMutableArray<UIViewController *> *todo = [NSMutableArray array];
            if (w.rootViewController) [todo addObject:w.rootViewController];
            for (NSUInteger i = 0; i < todo.count && i < 60; i++) {
                id c = AZAAsk(todo[i], @selector(userContext));
                if ([c respondsToSelector:@selector(profilePictureManager)] && [c respondsToSelector:@selector(preferences)]) return c;
                [todo addObjectsFromArray:todo[i].childViewControllers];
            }
        }
    }
    return nil;
}
// 50498765432 -> +504 9876-5432
static NSString *AZAPhone(id account) {
    NSString *(^digits)(NSString *) = ^NSString *(NSString *s) {
        return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    };
    NSString *n = digits(AZAString(account, @selector(phoneNumber)) ?: @""), *cc = digits(AZAString(account, @selector(selfCountryCallingCode)) ?: @"");
    if (n.length < 6) return nil;
    if (!cc.length || ![n hasPrefix:cc] || n.length - cc.length < 5) return [@"+" stringByAppendingString:n];
    NSString *r = [n substringFromIndex:cc.length];
    if (r.length == 8) r = [NSString stringWithFormat:@"%@-%@", [r substringToIndex:4], [r substringFromIndex:4]];
    else if (r.length == 10) r = [NSString stringWithFormat:@"%@ %@ %@", [r substringToIndex:3], [r substringWithRange:NSMakeRange(3, 3)], [r substringFromIndex:6]];
    else if (r.length == 9) r = [NSString stringWithFormat:@"%@ %@ %@", [r substringToIndex:3], [r substringWithRange:NSMakeRange(3, 3)], [r substringFromIndex:6]];
    return [NSString stringWithFormat:@"+%@ %@", cc, r];
}

static const CGFloat kPhoto = 116, kRadius = 26, kTop = 34;

@implementation AZAProfileView {
    CAGradientLayer *_halo;
    UIImageView *_photo, *_frame;
    UILabel *_about, *_name, *_phone, *_badge;
    UIView *_dot1, *_dot2;
}
+ (instancetype)headerForWidth:(CGFloat)w {
    AZAProfileView *v = [[self alloc] initWithFrame:CGRectMake(0, 0, w, kTop + kPhoto + 132)];
    [v reload];
    return v;
}
- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)w color:(UIColor *)c {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:w];
    l.textColor = c;
    l.textAlignment = NSTextAlignmentCenter;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.6;
    [self addSubview:l];
    return l;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    UIColor *gold = [AZATheme gold];
    _halo = [CAGradientLayer layer];
    _halo.type = kCAGradientLayerRadial;
    _halo.startPoint = CGPointMake(0.5, 0.5); _halo.endPoint = CGPointMake(1, 1);
    _halo.colors = @[(id)[gold colorWithAlphaComponent:0.30].CGColor, (id)[gold colorWithAlphaComponent:0.10].CGColor, (id)[gold colorWithAlphaComponent:0].CGColor];
    _halo.locations = @[@0.2, @0.6, @1];
    [self.layer addSublayer:_halo];

    _photo = [UIImageView new];
    _photo.contentMode = UIViewContentModeScaleAspectFill;
    _photo.clipsToBounds = YES;
    _photo.layer.cornerRadius = kRadius;
    _photo.backgroundColor = [AZATheme card];
    _photo.tintColor = UIColor.secondaryLabelColor;
    [self addSubview:_photo];
    _frame = [[UIImageView alloc] initWithImage:AZAGlassFrame(CGSizeMake(kPhoto, kPhoto), kRadius, 5)];
    [self addSubview:_frame];

    UIColor *bubble = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithRed:0.145 green:0.15 blue:0.15 alpha:1] : UIColor.whiteColor;
    }];
    _dot1 = [UIView new]; _dot2 = [UIView new];
    for (UIView *d in @[_dot1, _dot2]) { d.backgroundColor = bubble; [self addSubview:d]; }
    _about = [self label:15 weight:UIFontWeightMedium color:UIColor.labelColor];
    _about.adjustsFontSizeToFitWidth = NO;
    _about.lineBreakMode = NSLineBreakByTruncatingTail;
    _about.backgroundColor = bubble;
    _about.layer.cornerRadius = 18; _about.layer.masksToBounds = YES;
    _about.layer.borderWidth = 1; _about.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.28].CGColor;

    _name = [self label:27 weight:UIFontWeightBold color:UIColor.labelColor];
    _phone = [self label:15 weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
    _badge = [self label:13 weight:UIFontWeightSemibold color:[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithRed:0.90 green:0.76 blue:0.36 alpha:1] : [UIColor colorWithRed:0.52 green:0.40 blue:0.08 alpha:1];
    }]];
    _badge.text = [NSString stringWithFormat:@"Grupo AZA · v%@", AZA_VERSION];
    _badge.backgroundColor = [gold colorWithAlphaComponent:0.13];
    _badge.layer.cornerRadius = 15; _badge.layer.masksToBounds = YES;
    _badge.layer.borderWidth = 1; _badge.layer.borderColor = [gold colorWithAlphaComponent:0.55].CGColor;
    return self;
}
- (void)reload {
    id c = AZAContext(), prefs = AZAAsk(c, @selector(preferences)), about = AZAAsk(c, @selector(resolveEvolveAboutDataManagerProviding));
    NSString *name = AZAString(prefs, @selector(fullUserName)), *phone = AZAPhone(AZAAsk(c, @selector(accountProvider)));
    NSString *text = AZAString(about, @selector(textStatusText)), *emoji = AZAString(about, @selector(textStatusEmoji));
    if (!text && !emoji) text = AZAString(prefs, @selector(currentStatusText));
    if (emoji) text = text ? [NSString stringWithFormat:@"%@ %@", emoji, text] : emoji;
    _about.text = [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    _name.text = name ?: @"AZAWhats";
    _phone.text = phone;

    id pics = AZAAsk(c, @selector(profilePictureManager));
    UIImage *img = nil;
    @try {
        BOOL full = NO;
        if ([pics respondsToSelector:@selector(myProfilePictureReturningFullsizeImageAvailability:)]) img = [pics myProfilePictureReturningFullsizeImageAvailability:&full];
    } @catch (__unused NSException *e) {}
    if (![img isKindOfClass:UIImage.class]) img = AZAAsk(pics, @selector(myProfilePictureThumbnail));
    BOOL has = [img isKindOfClass:UIImage.class];
    _photo.image = has ? img : [UIImage systemImageNamed:@"person.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:48 weight:UIImageSymbolWeightRegular]];
    _photo.contentMode = has ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    static BOOL told;
    if (!told) { told = YES; AZALog(@"👤 perfil: contexto=%d foto=%d nombre=%d info=%d número=%d", c != nil, has, name != nil, text != nil, phone != nil); }
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, mid = w / 2, y = kTop + kPhoto;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _halo.frame = CGRectMake(mid - 150, kTop + kPhoto / 2 - 150, 300, 300);
    [CATransaction commit];
    _photo.frame = _frame.frame = CGRectMake(mid - kPhoto / 2, kTop, kPhoto, kPhoto);
    // Globo de la info, montado sobre la foto como en la pantalla "Tú"
    BOOL has = _about.text.length > 0;
    _about.hidden = _dot1.hidden = _dot2.hidden = !has;
    CGFloat bw = MIN(w - 150, MAX(72, ceil([_about sizeThatFits:CGSizeMake(CGFLOAT_MAX, 36)].width) + 34)), bx = mid - bw / 2;
    _about.frame = CGRectMake(bx, 8, bw, 36);
    CGFloat tail = MAX(bx, mid - kPhoto / 2) + 14;
    _dot1.frame = CGRectMake(tail, 36, 14, 14); _dot1.layer.cornerRadius = 7;
    _dot2.frame = CGRectMake(tail + 13, 52, 7, 7); _dot2.layer.cornerRadius = 3.5;
    _name.frame = CGRectMake(28, y + 12, w - 56, 34);
    _phone.frame = CGRectMake(28, y + 47, w - 56, 20);
    CGFloat gw = ceil([_badge sizeThatFits:CGSizeMake(CGFLOAT_MAX, 30)].width) + 32;
    _badge.frame = CGRectMake(mid - gw / 2, y + (_phone.text.length ? 78 : 56), gw, 30);
}
@end
