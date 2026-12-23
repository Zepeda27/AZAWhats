#import "AZAPrivacy.h"
#import "AZAChats.h"
#import "AZACards.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

#pragma mark - Excepciones por contacto

// aza_exceptions = { jid: { name, other, hide_bluetick: 0/1/2, … } }   0 = como los demás, 1 = mostrar, 2 = ocultar
static NSString *const kExc = @"aza_exceptions";
static NSLock *gLock;
static NSDictionary<NSString *, NSDictionary *> *gExc;        // también por su otro identificador
static NSArray<NSArray<NSString *> *> *AZAPerChat(void) {     // llave, icono, nombre, explicación
    return @[@[@"hide_bluetick", @"checkmark.circle", T(@"Visto azul", @"Blue ticks"), T(@"Que sepa que leíste sus mensajes", @"Let them know you read their messages")],
             @[@"hide_typing", @"ellipsis.bubble", T(@"\"Escribiendo…\"", @"\"Typing…\""), T(@"Y \"grabando audio…\"", @"And \"recording audio…\"")],
             @[@"hide_audio_mic", @"mic", T(@"Micrófono azul", @"Blue microphone"), T(@"Que sepa que oíste su nota de voz", @"Let them know you played their voice note")]];
}
static NSDictionary *AZAExceptions(void) {
    NSDictionary *d = [PREFS dictionaryForKey:kExc];
    return [d isKindOfClass:NSDictionary.class] ? d : @{};
}
static void AZALoadExceptions(void) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    [AZAExceptions() enumerateKeysAndObjectsUsingBlock:^(NSString *jid, NSDictionary *x, BOOL *stop) {
        if (![x isKindOfClass:NSDictionary.class]) return;
        all[jid] = x;
        if ([x[@"other"] isKindOfClass:NSString.class] && [x[@"other"] length]) all[x[@"other"]] = x;
    }];
    [gLock lock]; gExc = all.count ? [all copy] : nil; [gLock unlock];
}
static void AZASaveException(NSString *jid, NSDictionary *x) {
    NSMutableDictionary *d = [AZAExceptions() mutableCopy];
    d[jid] = x;
    [PREFS setObject:d forKey:kExc];
    AZALoadExceptions();
}
NSInteger AZAExceptionCount(void) { return (NSInteger)AZAExceptions().count; }

static NSSet<NSString *> *gQuiet;
void AZAQuietSet(NSString *jid, NSString *other) {
    NSMutableSet *s = [NSMutableSet set];
    for (NSString *k in @[jid ?: @"", other ?: @""]) if (k.length) [s addObject:k];
    [gLock lock]; gQuiet = s.count ? s : nil; [gLock unlock];
}
BOOL AZAQuiet(id who) {
    [gLock lock]; NSSet *q = gQuiet; [gLock unlock];
    if (!q || !who) return NO;
    NSString *jid = nil;
    @try { jid = AZAJidText(who); } @catch (__unused NSException *e) {}
    return jid && [q containsObject:jid];
}
BOOL AZAQuietOnly(id chats) {
    [gLock lock]; BOOL on = gQuiet != nil; [gLock unlock];
    if (!on || !chats) return NO;
    if (![chats conformsToProtocol:@protocol(NSFastEnumeration)]) return AZAQuiet(chats);
    BOOL any = NO;
    for (id c in chats) { any = YES; if (!AZAQuiet(c)) return NO; }
    return any;
}

BOOL AZAHideFor(NSString *key, id who) {
    if (AZAQuiet(who) && [@[@"hide_bluetick", @"hide_typing", @"hide_audio_mic"] containsObject:key]) return YES;
    [gLock lock]; NSDictionary *all = gExc; [gLock unlock];
    if (all && who) {
        NSString *jid = nil;
        @try { jid = AZAJidText(who); } @catch (__unused NSException *e) {}
        NSInteger rule = jid ? [all[jid][key] integerValue] : 0;
        if (rule == 1) return NO;
        if (rule == 2) return YES;
    }
    return AZAPrefOn(key);
}

#pragma mark - Horario

static NSString *const kSched = @"aza_schedule";              // { from, to (minutos), days (bits, domingo = 0), keys }
static NSArray<NSArray<NSString *> *> *AZATimed(void) {
    return @[@[@"hide_online", @"circle.dotted", T(@"Ocultar \"en línea\"", @"Hide \"online\"")],
             @[@"hide_bluetick", @"checkmark.circle", T(@"Ocultar visto azul", @"Hide blue ticks")],
             @[@"hide_typing", @"ellipsis.bubble", T(@"Ocultar \"escribiendo…\"", @"Hide \"typing…\"")],
             @[@"hide_audio_mic", @"mic.slash", T(@"Audios sin micrófono azul", @"Listen audio silently")],
             @[@"status_stealth", @"eye.slash", T(@"Ver estados sin que se note", @"View status without a trace")]];
}
static NSMutableDictionary *AZASched(void) {
    NSMutableDictionary *d = [@{ @"from": @(22 * 60), @"to": @(7 * 60), @"days": @127, @"keys": @[@"hide_online", @"hide_bluetick"] } mutableCopy];
    NSDictionary *s = [PREFS dictionaryForKey:kSched];
    for (NSString *k in @[@"from", @"to", @"days"]) if ([s[k] isKindOfClass:NSNumber.class]) d[k] = s[k];
    if ([s[@"keys"] isKindOfClass:NSArray.class]) d[@"keys"] = s[@"keys"];
    return d;
}
static NSSet<NSString *> *gNow;                                // lo que el horario oculta en este momento; nil = nada
static NSSet<NSString *> *AZACompute(NSDate *when) {
    if (![PREFS boolForKey:@"scheduled_avail"]) return nil;
    NSDictionary *s = AZASched();
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:when];
    NSInteger now = c.hour * 60 + c.minute, day = c.weekday - 1, from = [s[@"from"] integerValue], to = [s[@"to"] integerValue], days = [s[@"days"] integerValue];
    BOOL on;
    if (from == to) on = days >> day & 1;                       // todo el día
    else if (from < to) on = now >= from && now < to && (days >> day & 1);
    else on = (now >= from && (days >> day & 1)) || (now < to && (days >> ((day + 6) % 7) & 1));      // pasa de medianoche: cuenta el día en que empezó
    return on && [s[@"keys"] count] ? [NSSet setWithArray:s[@"keys"]] : nil;
}
BOOL AZAScheduleOn(NSString *key) {
    [gLock lock]; NSSet *s = gNow; [gLock unlock];
    return s && [s containsObject:key];
}
static void AZATick(void) {                                    // en el hilo principal
    NSSet *s = AZACompute(NSDate.date), *old;
    [gLock lock]; old = gNow; gNow = s; [gLock unlock];
    if (old == s || [old isEqual:s]) return;
    AZALog(@"🕙 disponibilidad programada: %@", s ? @"empieza a ocultar" : @"deja de ocultar");
    NSMutableSet *moved = [NSMutableSet setWithSet:old ?: NSSet.set];
    [moved unionSet:s ?: NSSet.set];
    for (NSString *k in moved) [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:k];
}
static NSString *AZAHour(NSInteger m) {
    NSDate *d = [NSCalendar.currentCalendar dateBySettingHour:m / 60 minute:m % 60 second:0 ofDate:NSDate.date options:0];
    return [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle];
}
NSString *AZAScheduleText(void) {
    if (![PREFS boolForKey:@"scheduled_avail"]) return nil;
    NSDictionary *s = AZASched();
    return [NSString stringWithFormat:@"%@ – %@", AZAHour([s[@"from"] integerValue]), AZAHour([s[@"to"] integerValue])];
}

__attribute__((constructor)) static void AZAPrivacyLoad(void) {
    gLock = [NSLock new];
    AZALoadExceptions();
    gNow = AZACompute(NSDate.date);
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:15 repeats:YES block:^(NSTimer *x) { AZATick(); }];
        t.tolerance = 5;
    }];
    [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { AZATick(); }];
    // Al cambiar "en línea" (a mano o por horario), que se note sin tener que reabrir WhatsApp
    [nc addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([@[@"hide_online", @"ghost_mode"] containsObject:n.object ?: @""]) dispatch_async(dispatch_get_main_queue(), ^{ AZAPresenceRefresh(); });
    }];
}

#pragma mark - Pantalla: una excepción

@interface AZAExceptionEdit : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSString *jid;
@end
@implementation AZAExceptionEdit { UITableView *_table; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AZAExceptions()[self.jid][@"name"];
    _table = AZACardTable(self, 20);
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 1 ? AZAPerChat().count : 1; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *x = AZAExceptions()[self.jid];
    if (ip.section == 0) return AZACardTitle(T(@"Solo con este contacto", @"Only with this contact"),
        T(@"\"Como los demás\" sigue lo que tengas en Privacidad.", @"\"Like everyone\" follows your Privacy settings."));
    if (ip.section == 2) {
        UITableViewCell *c = AZACardRow(@"trash", UIColor.systemRedColor, T(@"Quitar excepción", @"Remove exception"), UIColor.systemRedColor, nil, nil, nil);
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    NSArray *p = AZAPerChat()[ip.row];
    __weak AZAExceptionEdit *me = self;
    return AZACardMenu(p[1], p[2], p[3], @[@[@0, T(@"Como los demás", @"Like everyone")], @[@1, T(@"Mostrar", @"Show")], @[@2, T(@"Ocultar", @"Hide")]], [x[p[0]] integerValue], ^(NSInteger v) {
        NSMutableDictionary *n = [AZAExceptions()[me.jid] mutableCopy];
        n[p[0]] = @(v);
        if (n) AZASaveException(me.jid, n);
        [me refresh];
    });
}
- (void)refresh { [_table reloadData]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2) return;
    AZASaveException(self.jid, nil);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Pantalla: todas

@interface AZAExceptionsController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation AZAExceptionsController { UITableView *_table; UIButton *_add; NSArray<NSString *> *_jids; NSMutableDictionary<NSString *, UIImage *> *_faces; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Excepciones", @"Exceptions");
    _table = AZACardTable(self, 76);
    _add = AZABigButton(self, @selector(add));
    [_add setTitle:T(@"Agregar contacto", @"Add contact") forState:UIControlStateNormal];
    _add.backgroundColor = [AZATheme accent];
    [_add setTitleColor:AZAInkOn([AZATheme accent]) forState:UIControlStateNormal];
    _faces = [NSMutableDictionary dictionary];
    NSDictionary *mine = AZAExceptions();
    for (AZAChat *c in mine.count ? AZAChatList() : @[]) if (mine[c.jid] && c.face) _faces[c.jid] = c.face;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self load]; }
- (void)load {
    NSDictionary *d = AZAExceptions();
    _jids = [d keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"name"] ?: @"" localizedCaseInsensitiveCompare:y[@"name"] ?: @""]; }];
    [_table reloadData];
}
- (void)add {
    [AZAChatPicker from:self title:T(@"Elige un contacto", @"Pick a contact") groups:YES pick:^(AZAChat *c) {
        if (!AZAExceptions()[c.jid]) AZASaveException(c.jid, @{ @"name": c.name ?: @"", @"other": c.other ?: @"", @"hide_bluetick": @1, @"hide_typing": @1, @"hide_audio_mic": @1 });
        if (c.face) self->_faces[c.jid] = c.face;
        [self open:c.jid];
    }];
}
- (void)open:(NSString *)jid {
    AZAExceptionEdit *e = [AZAExceptionEdit new];
    e.jid = jid;
    [self.navigationController pushViewController:e animated:YES];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _jids.count ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s ? _jids.count : 1; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!ip.section) return AZACardTitle(T(@"Privacidad distinta para cada quien", @"Different privacy for each person"),
        T(@"Elige un contacto o grupo y decide si ve tu visto azul, tu \"escribiendo…\" y el micrófono azul. El \"en línea\" no se puede separar: WhatsApp lo manda igual para todos.",
          @"Pick a contact or group and decide whether they see your blue ticks, your \"typing…\" and the blue microphone. \"Online\" can't be split: WhatsApp sends it to everyone alike."));
    NSString *jid = _jids[ip.row];
    NSDictionary *x = AZAExceptions()[jid];
    NSMutableArray *say = [NSMutableArray array];
    for (NSArray *p in AZAPerChat()) {
        NSInteger v = [x[p[0]] integerValue];
        if (v) [say addObject:[NSString stringWithFormat:@"%@: %@", p[2], v == 1 ? T(@"mostrar", @"show") : T(@"ocultar", @"hide")]];
    }
    UIView *text = AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(x[@"name"], 16, UIFontWeightSemibold, UIColor.labelColor),
        AZAText(say.count ? [say componentsJoinedByString:@" · "] : T(@"Como los demás", @"Like everyone"), 12, UIFontWeightRegular, UIColor.secondaryLabelColor)]);
    UITableViewCell *c = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(_faces[jid], [jid hasSuffix:@"@g.us"], 44), text, AZAArrow()]), 10);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section) [self open:_jids[ip.row]];
}
@end

#pragma mark - Pantalla: horario

@interface AZAScheduleController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation AZAScheduleController { UITableView *_table; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Disponibilidad", @"Availability");
    _table = AZACardTable(self, 20);
}
- (void)set:(NSString *)k to:(id)v {
    NSMutableDictionary *s = AZASched();
    s[k] = v;
    [PREFS setObject:s forKey:kSched];
    AZATick();
}
- (void)flip:(UISwitch *)w {
    [PREFS setBool:w.on forKey:@"scheduled_avail"];
    AZATick();
    [_table reloadData];
}
- (void)time:(UIDatePicker *)p {
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:p.date];
    [self set:p.tag ? @"to" : @"from" to:@(c.hour * 60 + c.minute)];
}
- (void)day:(UIButton *)b {
    NSInteger days = [AZASched()[@"days"] integerValue] ^ (1 << b.tag);
    [self set:@"days" to:@(days)];
    [_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:2 inSection:1]] withRowAnimation:UITableViewRowAnimationNone];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return [PREFS boolForKey:@"scheduled_avail"] ? 3 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : s == 1 ? 3 : 1 + AZATimed().count; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (UITableViewCell *)daysCell {
    NSArray *names = NSCalendar.currentCalendar.veryShortStandaloneWeekdaySymbols, *full = NSCalendar.currentCalendar.weekdaySymbols;
    NSInteger days = [AZASched()[@"days"] integerValue], first = NSCalendar.currentCalendar.firstWeekday - 1;
    NSMutableArray *v = [NSMutableArray array];
    for (NSInteger i = 0; i < 7; i++) {
        NSInteger d = (first + i) % 7;
        BOOL on = days >> d & 1;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = d;
        [b setTitle:[names[d] uppercaseString] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [b setTitleColor:on ? AZAInkOn([AZATheme accent]) : UIColor.secondaryLabelColor forState:UIControlStateNormal];
        b.backgroundColor = on ? [AZATheme accent] : [AZATheme separator];
        b.layer.cornerRadius = 18;
        b.accessibilityLabel = full[d];
        if (on) b.accessibilityTraits |= UIAccessibilityTraitSelected;
        [b addTarget:self action:@selector(day:) forControlEvents:UIControlEventTouchUpInside];
        [NSLayoutConstraint activateConstraints:@[[b.widthAnchor constraintEqualToConstant:36], [b.heightAnchor constraintEqualToConstant:36]]];
        [v addObject:b];
    }
    UIStackView *row = AZAStack(UILayoutConstraintAxisHorizontal, 0, v);
    row.distribution = UIStackViewDistributionEqualSpacing;
    return AZACard(row, 12);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        UISwitch *w = [UISwitch new];
        w.on = [PREFS boolForKey:@"scheduled_avail"]; w.onTintColor = [AZATheme accent];
        [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
        AZAKeep(w);
        return AZACardRow(@"clock", UIColor.labelColor, T(@"Ocultarme por horario", @"Hide me on a schedule"), UIColor.labelColor, nil,
            T(@"La privacidad se prende sola a esa hora y se apaga al terminar", @"Privacy turns on by itself at that time and off afterwards"), @[w]);
    }
    NSDictionary *s = AZASched();
    if (ip.section == 1) {
        if (ip.row == 2) return [self daysCell];
        UIDatePicker *p = [UIDatePicker new];
        p.datePickerMode = UIDatePickerModeTime; p.preferredDatePickerStyle = UIDatePickerStyleCompact; p.tag = ip.row;
        NSInteger m = [s[ip.row ? @"to" : @"from"] integerValue];
        p.date = [NSCalendar.currentCalendar dateBySettingHour:m / 60 minute:m % 60 second:0 ofDate:NSDate.date options:0] ?: NSDate.date;
        [p addTarget:self action:@selector(time:) forControlEvents:UIControlEventValueChanged];
        AZAKeep(p);
        return AZACardRow(ip.row ? @"sunrise" : @"moon", UIColor.labelColor, ip.row ? T(@"Hasta", @"Until") : T(@"Desde", @"From"), UIColor.labelColor, nil, nil, @[p]);
    }
    if (!ip.row) return AZACardTitle(T(@"Qué se oculta", @"What gets hidden"), T(@"Lo que ya tengas prendido en Privacidad sigue oculto todo el día.", @"Anything already on in Privacy stays hidden all day."));
    NSArray *p = AZATimed()[ip.row - 1];
    BOOL on = [s[@"keys"] containsObject:p[0]];
    UIImageView *check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:on ? @"checkmark.circle.fill" : @"circle" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightRegular]]];
    check.tintColor = on ? [AZATheme accent] : UIColor.tertiaryLabelColor;
    AZAKeep(check);
    UITableViewCell *c = AZACardRow(p[1], UIColor.labelColor, p[2], UIColor.labelColor, nil, nil, @[check]);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2 || !ip.row) return;
    NSMutableArray *k = [AZASched()[@"keys"] mutableCopy];
    NSString *key = AZATimed()[ip.row - 1][0];
    if ([k containsObject:key]) [k removeObject:key]; else [k addObject:key];
    [self set:@"keys" to:k];
    [t reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
}
@end
