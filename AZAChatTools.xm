#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZANotes.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Pendientes en chat (chat_notes) · Respuestas rápidas (quick_replies)
// (puntos revisados en WhatsApp 26.49.75)
// =====================================================================

@interface NSObject (AZAChatTools)
- (id)chatSession;
- (id)chatJID;
- (NSString *)stringRepresentation;
- (NSString *)displayName;
- (UIView *)headerView;
@end

static NSString *AZAJidOf(id session) {
    if (![session respondsToSelector:@selector(chatJID)]) return nil;
    id jid = [session chatJID];
    if (![jid respondsToSelector:@selector(stringRepresentation)]) return nil;
    NSString *s = [jid stringRepresentation];
    return [s isKindOfClass:NSString.class] ? s : nil;
}
static UIColor *AZANoteYellow(void) { return [UIColor colorWithRed:1.0 green:0.80 blue:0.18 alpha:1]; }

// ---------------------------------------------------------------------
// La barrita amarilla: tocar = editar, deslizar hacia arriba = esconder
// hasta la próxima vez que se abra el chat.
// ---------------------------------------------------------------------
@interface AZANoteBar : UIControl
@property (nonatomic, strong) UILabel *label;
@property (nonatomic) BOOL dismissed;
@end
@implementation AZANoteBar
- (instancetype)init {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = AZANoteYellow();
        self.layer.cornerRadius = 12;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.18; self.layer.shadowRadius = 5; self.layer.shadowOffset = CGSizeMake(0, 2);
        UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"note.text"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]];
        ic.tintColor = UIColor.blackColor;
        ic.contentMode = UIViewContentModeCenter;
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        _label.textColor = UIColor.blackColor;
        _label.numberOfLines = 2;
        for (UIView *v in @[ic, _label]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
        [NSLayoutConstraint activateConstraints:@[
            [ic.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
            [ic.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [ic.widthAnchor constraintEqualToConstant:20],
            [_label.leadingAnchor constraintEqualToAnchor:ic.trailingAnchor constant:8],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(hideNow)];
        up.direction = UISwipeGestureRecognizerDirectionUp;
        [self addGestureRecognizer:up];
    }
    return self;
}
- (void)hideNow {
    self.dismissed = YES;
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; } completion:^(BOOL f) { self.hidden = YES; self.alpha = 1; }];
}
@end

static char kBar, kPress;

// WhatsApp a veces pone su propia franja arriba (mensaje fijado, etc.): la nuestra va debajo.
static CGFloat AZABarTop(UIViewController *vc, UIView *bar) {
    UIView *root = vc.view;
    CGFloat top = root.safeAreaInsets.top, W = root.bounds.size.width;
    for (int pass = 0; pass < 3; pass++) {
        CGFloat before = top;
        for (UIView *v in root.subviews) {
            if (v == bar || v.hidden || v.alpha < 0.05 || [v isKindOfClass:UIScrollView.class]) continue;
            CGRect f = v.frame;
            if (f.size.width < W * 0.7 || f.size.height < 24 || f.size.height > 110) continue;
            if (CGRectGetMinY(f) <= top + 8 && CGRectGetMaxY(f) > top) top = CGRectGetMaxY(f);
        }
        if (top == before) break;
    }
    return top + 6;
}

static void AZAUpdateBar(UIViewController *vc) {
    AZANoteBar *bar = objc_getAssociatedObject(vc, &kBar);
    NSString *text = AZAPrefOn(@"chat_notes") && [vc respondsToSelector:@selector(chatSession)]
                   ? [AZANotes textFor:AZAJidOf([(id)vc chatSession])] : nil;
    if (!text.length) { bar.hidden = YES; return; }
    if (!bar) {
        bar = [AZANoteBar new];
        objc_setAssociatedObject(vc, &kBar, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addTarget:vc action:@selector(aza_editNote) forControlEvents:UIControlEventTouchUpInside];
        bar.layer.zPosition = 50;
        [vc.view addSubview:bar];
    }
    if (![bar.label.text isEqualToString:text]) { bar.dismissed = NO; bar.label.text = text; }
    bar.accessibilityLabel = text;
    bar.hidden = bar.dismissed;
    if (bar.hidden) return;
    CGFloat w = vc.view.bounds.size.width - 24;
    CGFloat h = ceil([bar.label sizeThatFits:CGSizeMake(w - 52, CGFLOAT_MAX)].height) + 18;
    CGRect f = CGRectMake(12, AZABarTop(vc, bar), w, MAX(38, h));
    if (!CGRectEqualToRect(bar.frame, f)) bar.frame = f;
}

static void AZAAddPress(UIViewController *vc) {
    UIView *head = [vc respondsToSelector:@selector(headerView)] ? [(id)vc headerView] : nil;
    if (![head isKindOfClass:UIView.class]) head = vc.navigationItem.titleView;
    if (!head || objc_getAssociatedObject(head, &kPress)) return;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:vc action:@selector(aza_notePress:)];
    g.minimumPressDuration = 0.45;
    [head addGestureRecognizer:g];
    objc_setAssociatedObject(head, &kPress, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@interface WAChatViewController : UIViewController
- (void)aza_editNote;
@end

%hook WAChatViewController
- (void)viewDidLoad {
    %orig;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(aza_notesChanged) name:kAZANotesChanged object:nil];
}
- (void)viewWillAppear:(BOOL)a {
    %orig;
    AZANoteBar *bar = objc_getAssociatedObject(self, &kBar);
    bar.dismissed = NO;
}
- (void)viewDidAppear:(BOOL)a {
    %orig;
    AZAAddPress(self);
    AZAUpdateBar(self);
    // Solo aquí se trae al frente: hacerlo en cada acomodo podría repetir el acomodo sin fin
    UIView *bar = objc_getAssociatedObject(self, &kBar);
    if (bar) [self.view bringSubviewToFront:bar];
}
- (void)viewDidLayoutSubviews { %orig; AZAUpdateBar(self); }
%new
- (void)aza_notesChanged {
    if (![NSThread isMainThread]) { dispatch_async(dispatch_get_main_queue(), ^{ AZAUpdateBar(self); }); return; }
    AZAUpdateBar(self);
}
%new
- (void)aza_editNote {
    id s = [(id)self chatSession];
    NSString *name = [s respondsToSelector:@selector(displayName)] ? [s displayName] : nil;
    [AZANotes editFrom:self jid:AZAJidOf(s) name:[name isKindOfClass:NSString.class] ? name : nil];
}
%new
- (void)aza_notePress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !AZAPrefOn(@"chat_notes") || self.presentedViewController) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self aza_editNote];
}
%end

// ---------------------------------------------------------------------
// Punto amarillo en la lista, en los chats que tienen un pendiente
// ---------------------------------------------------------------------
@interface WAChatSessionCell : UITableViewCell
@end
static char kDot;
static NSHashTable *gCells;
static NSUInteger gNoteCount = NSNotFound;   // sin pendientes no hacemos nada al deslizar

static void AZADot(WAChatSessionCell *cell) {
    UIView *dot = objc_getAssociatedObject(cell, &kDot);
    BOOL show = gNoteCount && AZAPrefOn(@"chat_notes") && [cell respondsToSelector:@selector(chatSession)]
             && [AZANotes textFor:AZAJidOf([(id)cell chatSession])].length;
    if (!show) { dot.hidden = YES; return; }
    if (!dot) {
        dot = [UIView new];
        dot.backgroundColor = AZANoteYellow();
        dot.layer.cornerRadius = 4.5;
        dot.userInteractionEnabled = NO;
        objc_setAssociatedObject(cell, &kDot, dot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell.contentView addSubview:dot];
    }
    CGSize s = cell.contentView.bounds.size;
    BOOL rtl = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    dot.frame = CGRectMake(rtl ? s.width - 13 : 4, (s.height - 9) / 2, 9, 9);
    dot.hidden = NO;
    [cell.contentView bringSubviewToFront:dot];
}

%hook WAChatSessionCell
- (void)layoutSubviews {
    %orig;
    if (gNoteCount == NSNotFound) gNoteCount = [AZANotes all].count;
    [gCells addObject:self];
    AZADot(self);
}
- (void)setChatSession:(id)s { %orig; if (gNoteCount != NSNotFound) AZADot(self); }
%end

// ---------------------------------------------------------------------
// Respuestas rápidas: "/precios " se cambia por el mensaje guardado.
// ---------------------------------------------------------------------
static NSString *gLastWord = nil;     // lo último escrito tras "/", por si el autocorrector lo cambia al poner el espacio
static BOOL gExpanding = NO;

// Devuelve el rango de "/palabra" justo antes de `end`, o NSNotFound.
static NSRange AZASlashWord(NSString *t, NSUInteger end) {
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSUInteger i = end;
    while (i > 0 && ![ws characterIsMember:[t characterAtIndex:i - 1]]) { i--; if (end - i > 40) return NSMakeRange(NSNotFound, 0); }
    if (end - i < 2 || [t characterAtIndex:i] != '/') return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(i, end - i);
}

static void AZATyped(UITextView *tv) {
    if (gExpanding || !AZAPrefOn(@"quick_replies") || tv.markedTextRange) return;
    NSString *t = tv.text; NSRange sel = tv.selectedRange;
    if (sel.length || !sel.location || sel.location > t.length) return;
    if ([t characterAtIndex:sel.location - 1] != ' ') {
        NSRange w = AZASlashWord(t, sel.location);
        gLastWord = w.location == NSNotFound ? nil : [t substringWithRange:NSMakeRange(w.location + 1, w.length - 1)];
        return;
    }
    NSString *typed = gLastWord; gLastWord = nil;
    NSRange w = AZASlashWord(t, sel.location - 1);
    if (w.location == NSNotFound) return;
    NSString *msg = [AZAQuick textForKey:[t substringWithRange:NSMakeRange(w.location + 1, w.length - 1)]]
                 ?: (typed ? [AZAQuick textForKey:typed] : nil);
    if (!msg.length) return;
    NSRange all = NSMakeRange(w.location, w.length + 1);
    dispatch_async(dispatch_get_main_queue(), ^{      // dejar que el teclado termine con el espacio
        if (![tv.text isEqualToString:t]) return;
        UITextPosition *a = [tv positionFromPosition:tv.beginningOfDocument offset:all.location];
        UITextPosition *b = a ? [tv positionFromPosition:a offset:all.length] : nil;
        UITextRange *r = b ? [tv textRangeFromPosition:a toPosition:b] : nil;
        if (!r) return;
        gExpanding = YES;
        [tv replaceRange:r withText:msg];
        gExpanding = NO;
    });
}

%ctor {
    gCells = [NSHashTable weakObjectsHashTable];
    %init;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UITextViewTextDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        static Class c; if (!c) c = objc_getClass("WAInputTextView");
        if (c && [n.object isKindOfClass:c]) AZATyped(n.object);
    }];
    void (^refresh)(NSNotification *) = ^(NSNotification *n) {
        if ([n.name isEqualToString:kAZAPrefChanged] && ![n.object isEqual:@"chat_notes"]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            gNoteCount = [AZANotes all].count;
            for (UIView *c in gCells.allObjects) [c setNeedsLayout];
        });
    };
    [nc addObserverForName:kAZANotesChanged object:nil queue:nil usingBlock:refresh];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:refresh];
}
