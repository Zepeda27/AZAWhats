#import "AZACards.h"
#import "AZATheme.h"

// AZAWhats — Piezas de las pantallas de tarjetas

UIColor *AZAHex(uint32_t c) { return [UIColor colorWithRed:(c >> 16) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1]; }
UIColor *AZAInkOn(UIColor *back) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [back getRed:&r green:&g blue:&b alpha:&a];
    return 0.299 * r + 0.587 * g + 0.114 * b > 0.55 ? UIColor.blackColor : UIColor.whiteColor;
}
UILabel *AZAText(NSString *s, CGFloat size, UIFontWeight w, UIColor *c) {
    UILabel *l = [UILabel new];
    l.text = s; l.font = [UIFont systemFontOfSize:size weight:w]; l.textColor = c; l.numberOfLines = 0;
    return l;
}
UIStackView *AZAStack(UILayoutConstraintAxis axis, CGFloat gap, NSArray *views) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = axis; s.spacing = gap;
    if (axis == UILayoutConstraintAxisHorizontal) s.alignment = UIStackViewAlignmentCenter;
    return s;
}
void AZAKeep(UIView *v) {                  // que no se encoja ni se estire a lo ancho
    [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
}

UIView *AZASymbol(NSString *name, UIColor *color) {
    UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]];
    i.tintColor = color; i.contentMode = UIViewContentModeCenter;
    [i.widthAnchor constraintEqualToConstant:26].active = YES;
    return i;
}
UIView *AZABadge(NSString *text, UIColor *color) {
    UILabel *b = AZAText([NSString stringWithFormat:@"  %@  ", text], 11, UIFontWeightBold, color);
    b.backgroundColor = [color colorWithAlphaComponent:0.18];
    b.layer.cornerRadius = 9; b.clipsToBounds = YES;
    [b.heightAnchor constraintEqualToConstant:18].active = YES;
    AZAKeep(b);
    return b;
}
UIView *AZAArrow(void) {
    UIImageView *a = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]]];
    a.tintColor = [AZATheme chevron]; AZAKeep(a);
    return a;
}

UITableViewCell *AZACard(UIView *content, CGFloat pad) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [c.contentView addSubview:content];
    NSLayoutConstraint *low = [content.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-pad];
    low.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:pad], low,
        [content.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],
    ]];
    return c;
}
UITableViewCell *AZACardTitle(NSString *title, NSString *info) {
    NSMutableArray *a = [NSMutableArray arrayWithObject:AZAText(title, 17, UIFontWeightBold, UIColor.labelColor)];
    if (info.length) [a addObject:AZAText(info, 13, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    return AZACard(AZAStack(UILayoutConstraintAxisVertical, 2, a), 14);
}
UITableViewCell *AZACardRow(NSString *icon, UIColor *tint, NSString *title, UIColor *titleColor, UIView *badge, NSString *info, NSArray<UIView *> *right) {
    UIView *head = AZAText(title, 16, UIFontWeightSemibold, titleColor);
    if (badge) {
        UIView *fill = [UIView new];
        [fill setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
        head = AZAStack(UILayoutConstraintAxisHorizontal, 6, @[head, badge, fill]);
    }
    NSMutableArray *text = [NSMutableArray arrayWithObject:head];
    if (info.length) [text addObject:AZAText(info, 12, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    NSMutableArray *row = [NSMutableArray arrayWithObjects:AZASymbol(icon, tint), AZAStack(UILayoutConstraintAxisVertical, 2, text), nil];
    [row addObjectsFromArray:right ?: @[]];
    return AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 10, row), 12);
}
UITableViewCell *AZACardMenu(NSString *icon, NSString *title, NSString *info, NSArray<NSArray *> *options, NSInteger now, void (^set)(NSInteger)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    NSMutableArray *acts = [NSMutableArray array];
    for (NSArray *o in options) {
        NSInteger v = [o[0] integerValue];
        UIAction *a = [UIAction actionWithTitle:o[1] image:nil identifier:nil handler:^(UIAction *x) { set(v); }];
        a.state = v == now ? UIMenuElementStateOn : UIMenuElementStateOff;
        if (v == now) [b setTitle:[o[1] stringByAppendingString:@" "] forState:UIControlStateNormal];
        [acts addObject:a];
    }
    b.menu = [UIMenu menuWithTitle:@"" children:acts];
    b.showsMenuAsPrimaryAction = YES;
    b.titleLabel.font = [UIFont systemFontOfSize:16];
    b.tintColor = [AZATheme accent];
    [b setImage:[UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    b.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;       // la flechita, después del texto
    AZAKeep(b);
    return AZACardRow(icon, UIColor.labelColor, title, UIColor.labelColor, nil, info, @[b]);
}

UIButton *AZABigButton(UIViewController *vc, SEL tap) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    b.layer.cornerRadius = 25;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b addTarget:vc action:tap forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:b];
    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [b.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20], [b.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
        [b.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12], [b.heightAnchor constraintEqualToConstant:50],
    ]];
    return b;
}
UITableView *AZACardTable(UIViewController<UITableViewDataSource, UITableViewDelegate> *vc, CGFloat bottom) {
    UITableView *t = [[UITableView alloc] initWithFrame:vc.view.bounds style:UITableViewStyleInsetGrouped];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.dataSource = vc; t.delegate = vc;
    t.rowHeight = UITableViewAutomaticDimension; t.estimatedRowHeight = 70;
    [AZATheme styleTable:t];
    t.contentInset = UIEdgeInsetsMake(0, 0, bottom, 0);
    [vc.view addSubview:t];
    return t;
}

@implementation AZABar
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 8); }
- (void)setParts:(NSArray<NSArray *> *)p {
    _parts = [p copy];
    [self.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    for (NSArray *x in _parts) { UIView *v = [UIView new]; v.backgroundColor = x[1]; [self addSubview:v]; }
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, gap = _parts.count > 1 ? 3 : 0, x = 0;
    CGFloat room = w - gap * (_parts.count - 1), least = h;          // hasta lo más chico se ve
    double extra = 0, big = 0;
    for (NSArray *p in _parts) { double k = _full > 0 ? [p[0] doubleValue] / _full * room : 0; if (k < least) extra += least - k; else big += k; }
    NSUInteger i = 0;
    for (UIView *v in self.subviews) {
        double k = _full > 0 ? [_parts[i++][0] doubleValue] / _full * room : 0;
        k = k < least ? least : k - (_parts.count > 1 && big > 0 ? extra * k / big : 0);
        v.frame = CGRectMake(x, 0, MAX(0, k), h);
        v.layer.cornerRadius = h / 2;
        x += k + gap;
    }
    self.layer.cornerRadius = h / 2;
}
@end
