#import "AZAPins.h"
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Más chats fijos (more_pins)
// WhatsApp deja fijar 3; más es parte de su suscripción de pago y aquí no se toca. Esto es otra
// cosa: una lista propia de AZAWhats, guardada en el teléfono (aza_pins), que se ve como una fila
// de caras arriba de Chats. El orden de la lista de WhatsApp y sus 3 fijados quedan igual.
// El lugar en pantalla lo da AZAStatusTray.xm (la fila de los filtros se hace más alta).
// Los chats bloqueados no salen: AZAChatList nunca los entrega.
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kPins = @"aza_pins";                        // @[@{jid, other}], en el orden en que se ven
static const CGFloat kFace = 54, kWide = 68, kHigh = 84;

@interface NSObject (AZAPins)
- (int)unreadCount;
@end

static NSArray<NSDictionary *> *AZAPinList(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (id p in [NSUserDefaults.standardUserDefaults arrayForKey:kPins])
        if ([p isKindOfClass:NSDictionary.class] && [p[@"jid"] isKindOfClass:NSString.class] && [p[@"jid"] length]) [a addObject:p];
    return a;
}
static BOOL AZASame(NSDictionary *p, NSString *jid, NSString *other) {   // un mismo contacto puede venir con dos identificadores
    for (NSString *k in @[jid ?: @"", other ?: @""]) if (k.length && ([p[@"jid"] isEqual:k] || [p[@"other"] isEqual:k])) return YES;
    return NO;
}
static void AZAPinSave(NSArray *a) {
    [NSUserDefaults.standardUserDefaults setObject:a forKey:kPins];
    [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:@"more_pins"];
}
NSUInteger AZAPinsCount(void) { return AZAPinList().count; }
BOOL AZAPinsOn(void) { return AZAPrefOn(@"more_pins") && AZAPinsCount() > 0; }
CGFloat AZAPinsHeight(void) { return kHigh; }
BOOL AZAPinned(NSString *jid, NSString *other) {
    for (NSDictionary *p in AZAPinList()) if (AZASame(p, jid, other)) return YES;
    return NO;
}
void AZAPinSet(NSString *jid, NSString *other, BOOL on) {
    if (!jid.length) return;
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *p in AZAPinList()) if (!AZASame(p, jid, other)) [a addObject:p];
    if (on) [a addObject:@{ @"jid": jid, @"other": other ?: jid }];
    AZALog(@"📌 fijos: %lu", (unsigned long)a.count);
    AZAPinSave(a);
}
static NSArray<AZAChat *> *AZAPinChats(void) {
    NSArray<AZAChat *> *all = AZAChatList();
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *p in AZAPinList()) for (AZAChat *c in all) if (AZASame(p, c.jid, c.other)) { [out addObject:c]; break; }
    return out;
}

#pragma mark - Una cara

@interface AZAPinFace : UIButton
@property (nonatomic, strong) AZAChat *chat;
- (void)count;
@end
@implementation AZAPinFace { UIImageView *_face; UILabel *_name, *_dot; UIView *_ring; int _n; }
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _face = [UIImageView new];
    _face.clipsToBounds = YES;
    _face.tintColor = UIColor.secondaryLabelColor;
    _face.layer.cornerCurve = kCACornerCurveContinuous;
    _name = [UILabel new];
    _name.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _name.textColor = UIColor.labelColor;
    _name.textAlignment = NSTextAlignmentCenter;
    _dot = [UILabel new];
    _dot.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    _dot.textAlignment = NSTextAlignmentCenter;
    _dot.clipsToBounds = YES;
    _dot.hidden = YES;
    for (UIView *v in @[_face, _name, _dot]) { v.userInteractionEnabled = NO; [self addSubview:v]; }
    self.isAccessibilityElement = YES;
    return self;
}
- (void)setChat:(AZAChat *)c {
    _chat = c;
    UIImage *i = c.face;
    _face.image = i ?: [UIImage systemImageNamed:c.group ? @"person.2.fill" : @"person.fill"];
    _face.contentMode = i ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    _face.backgroundColor = i ? UIColor.clearColor : [AZATheme separator];
    _face.layer.cornerRadius = [NSUserDefaults.standardUserDefaults boolForKey:@"square_avatars"] ? kFace * 0.26 : kFace / 2;
    // El primer nombre alcanza; en un grupo, lo que quepa
    _name.text = c.group ? c.name : [c.name componentsSeparatedByString:@" "].firstObject.length ? [c.name componentsSeparatedByString:@" "].firstObject : c.name;
    _n = -99;
    [self count];
}
- (void)count {
    int n = [_chat.session respondsToSelector:@selector(unreadCount)] ? [_chat.session unreadCount] : 0;
    if (n == _n) return;
    _n = n;
    _dot.hidden = n == 0;
    _dot.text = n > 99 ? @"99+" : n > 0 ? [NSString stringWithFormat:@"%d", n] : @"";      // negativo: marcado como no leído a mano
    _dot.backgroundColor = [AZATheme accent];
    _dot.textColor = AZAInkOn([AZATheme accent]);
    self.accessibilityLabel = n > 0 ? [NSString stringWithFormat:T(@"%@, %d sin leer", @"%@, %d unread"), _chat.name, n] : _chat.name;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    _face.frame = CGRectMake((w - kFace) / 2, 5, kFace, kFace);
    _name.frame = CGRectMake(1, 5 + kFace + 4, w - 2, 15);
    CGFloat d = _n < 0 ? 14 : MAX(19, ceil([_dot sizeThatFits:CGSizeMake(60, 19)].width) + 9), h = _n < 0 ? 14 : 19;
    _dot.frame = CGRectMake(MIN(CGRectGetMaxX(_face.frame) - d + 5, w - d), 2, d, h);
    _dot.layer.cornerRadius = h / 2;
}
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; self.alpha = h ? 0.6 : 1; }
@end

#pragma mark - La fila

@implementation AZAPinsRow { UIScrollView *_scroll; NSMutableArray<AZAPinFace *> *_faces; NSTimer *_tick; CFAbsoluteTime _at; int _tries; }
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _faces = [NSMutableArray array];
    _scroll = [UIScrollView new];
    _scroll.showsHorizontalScrollIndicator = NO;
    _scroll.alwaysBounceHorizontal = YES;
    _scroll.scrollsToTop = NO;
    [self addSubview:_scroll];
    return self;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_tick invalidate]; _tick = nil;
    if (!self.window) return;
    __weak typeof(self) me = self;
    _tick = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) {
        typeof(self) s = me;
        if (!s) { [t invalidate]; return; }
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || s.hidden) return;
        BOOL miss = !s->_faces.count;                              // al abrir WhatsApp, los chats y las fotos tardan un poco en estar
        for (AZAPinFace *f in s->_faces) { [f count]; miss = miss || !f.chat.face; }
        if (miss && ++s->_tries <= 4) [s refresh];
    }];
    _tick.tolerance = 0.5;
    if (CFAbsoluteTimeGetCurrent() - _at > 20) [self refresh];     // por si cambió una foto, un nombre, o un chat se borró o bloqueó
}
- (void)dealloc { [_tick invalidate]; }
- (void)refresh {
    NSArray<AZAChat *> *chats = AZAPinsOn() && AZAWAContext() ? AZAPinChats() : @[];
    _at = chats.count ? CFAbsoluteTimeGetCurrent() : 0;
    while (_faces.count > chats.count) { [_faces.lastObject removeFromSuperview]; [_faces removeLastObject]; }
    while (_faces.count < chats.count) {
        AZAPinFace *b = [[AZAPinFace alloc] initWithFrame:CGRectMake(0, 0, kWide, kHigh)];
        [b addTarget:self action:@selector(open:) forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:b];
        [_faces addObject:b];
    }
    for (NSUInteger i = 0; i < chats.count; i++) { _faces[i].chat = chats[i]; _faces[i].menu = [self menuFor:chats[i] first:i == 0]; }
    [self setNeedsLayout];
}
- (UIMenu *)menuFor:(AZAChat *)c first:(BOOL)first {
    NSString *jid = c.jid, *other = c.other;
    NSMutableArray *a = [NSMutableArray array];
    if (!first) [a addObject:[UIAction actionWithTitle:T(@"Poner de primero", @"Move to front") image:[UIImage systemImageNamed:@"arrow.left.to.line"] identifier:nil handler:^(UIAction *x) {
        NSMutableArray *l = [NSMutableArray array];
        for (NSDictionary *p in AZAPinList()) if (AZASame(p, jid, other)) [l insertObject:p atIndex:0]; else [l addObject:p];
        AZAPinSave(l);
    }]];
    UIAction *del = [UIAction actionWithTitle:T(@"Quitar de aquí", @"Remove from here") image:[UIImage systemImageNamed:@"pin.slash"] identifier:nil handler:^(UIAction *x) { AZAPinSet(jid, other, NO); }];
    del.attributes = UIMenuElementAttributesDestructive;
    [a addObject:del];
    return [UIMenu menuWithTitle:c.name ?: @"" children:a];
}
- (void)open:(AZAPinFace *)b {
    if (!b.chat.session || self.host.presentedViewController) return;
    AZAOpenSession(b.chat.session);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _scroll.frame = self.bounds;
    CGFloat x = 6;
    for (AZAPinFace *b in _faces) { b.frame = CGRectMake(x, 0, kWide, kHigh); x += kWide + 2; }
    _scroll.contentSize = CGSizeMake(x + 4, kHigh);
}
@end

#pragma mark - Pantalla

@implementation AZAPinsController { NSMutableArray<AZAChat *> *_chats; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Mis chats fijos", @"My pinned chats");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    [self load];
}
- (void)load {
    _chats = [AZAPinChats() mutableCopy];
    self.tableView.editing = _chats.count > 0;
    [self.tableView reloadData];
}
- (void)keep {                                                     // los que no se ven ahora (bloqueados) no se pierden: quedan al final
    NSMutableArray *l = [NSMutableArray array];
    for (AZAChat *c in _chats) [l addObject:@{ @"jid": c.jid, @"other": c.other ?: c.jid }];
    NSArray<AZAChat *> *all = AZAChatList();
    for (NSDictionary *p in AZAPinList()) {
        BOOL seen = NO;
        for (AZAChat *c in all) if (AZASame(p, c.jid, c.other)) { seen = YES; break; }
        if (!seen) [l addObject:p];
    }
    AZAPinSave(l);
}
- (void)add {
    [AZAChatPicker from:self title:T(@"¿Qué chat quieres fijar?", @"Which chat do you want to pin?") groups:YES pick:^(AZAChat *c) {
        if (AZAPinned(c.jid, c.other)) return;
        if (!AZAPrefSet(@"more_pins")) [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"more_pins"];
        AZAPinSet(c.jid, c.other, YES);
        [self load];
    }];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, _chats.count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_chats.count) return AZACardTitle(T(@"Fija los que quieras", @"Pin as many as you like"), T(@"Toca + para elegir un chat. También puedes mantenerlo presionado en la lista › Fijar arriba.", @"Tap + to pick a chat. You can also hold it in the list › Pin on top."));
    AZAChat *c = _chats[ip.row];
    return AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(c.face, c.group, 40), AZAText(c.name, 16, UIFontWeightSemibold, UIColor.labelColor)]), 8);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip { [t deselectRowAtIndexPath:ip animated:YES]; if (!_chats.count) [self add]; }
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return _chats.count > 0; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip { return _chats.count > 0; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
    AZAChat *c = _chats[a.row];
    [_chats removeObjectAtIndex:a.row];
    [_chats insertObject:c atIndex:b.row];
    [self keep];
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e != UITableViewCellEditingStyleDelete || ip.row >= (NSInteger)_chats.count) return;
    AZAChat *c = _chats[ip.row];
    AZAPinSet(c.jid, c.other, NO);
    [self load];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"Salen como una fila de fotos arriba de Chats, con sus mensajes sin leer. Los 3 que fijas en WhatsApp siguen aparte.", @"They show as a row of photos above Chats, with their unread messages. The 3 you pin in WhatsApp stay separate.");
}
@end
