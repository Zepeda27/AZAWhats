#import "AZAFocus.h"
#import <objc/runtime.h>
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Modo concentración (aza_focus_*)
// Filtra las notificaciones en el gancho de la app (AZANotifSound): si el modo está
// activo y el chat no está en la lista de permitidos, se oculta el aviso. Los
// recordatorios (aza_rem_) nunca se tocan. Si no se puede identificar el chat, se
// deja pasar (no silenciar a ciegas).
//   aza_focus_on    : activado a mano (BOOL)
//   aza_focus_sched : programación activada (BOOL)
//   aza_focus_days  : días (weekday de NSCalendar: 1=Dom..7=Sáb)
//   aza_focus_from / aza_focus_to : minutos desde medianoche (from==to => todo el día)
//   aza_focus_allow : { "<jid>": "<nombre a mostrar>" }
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSUserDefaults *D(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *const kOn = @"aza_focus_on", *const kSched = @"aza_focus_sched",
    *const kDays = @"aza_focus_days", *const kFrom = @"aza_focus_from", *const kTo = @"aza_focus_to",
    *const kAllow = @"aza_focus_allow";

static NSDictionary *AllowMap(void) { return [D() dictionaryForKey:kAllow] ?: @{}; }
static void AllowSave(NSDictionary *m) { [D() setObject:m forKey:kAllow]; [D() synchronize]; }

static NSString *JIDUser(NSString *s) {
    if (!s.length) return nil;
    NSRange a = [s rangeOfString:@"@"];
    NSString *u = (a.location == NSNotFound) ? s : [s substringToIndex:a.location];
    NSRange c = [u rangeOfString:@":"];
    if (c.location != NSNotFound) u = [u substringToIndex:c.location];
    return u.length ? u : nil;
}

BOOL AZAFocusAllowed(NSString *jid) {
    NSString *u = JIDUser(jid); if (!u) return NO;
    for (NSString *k in AllowMap()) if ([JIDUser(k) isEqualToString:u]) return YES;
    return NO;
}
void AZAFocusSetAllowed(NSString *jid, NSString *name, BOOL allowed) {
    if (!jid.length) return;
    NSMutableDictionary *m = [AllowMap() mutableCopy];
    if (allowed) m[jid] = name.length ? name : jid;
    else [m removeObjectForKey:jid];
    AllowSave(m);
}

BOOL AZAFocusActiveNow(void) {
    NSUserDefaults *d = D();
    if ([d boolForKey:kOn]) return YES;
    if (![d boolForKey:kSched]) return NO;
    NSArray *days = [d arrayForKey:kDays];
    if (!days.count) return NO;
    NSDateComponents *c = [NSCalendar.currentCalendar components:(NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:NSDate.date];
    if (![days containsObject:@(c.weekday)]) return NO;
    NSInteger from = [d integerForKey:kFrom], to = [d integerForKey:kTo];
    if (from == to) return YES;                       // todo el día
    NSInteger m = c.hour * 60 + c.minute;
    if (from < to) return (m >= from && m < to);
    return (m >= from || m < to);                     // cruza medianoche
}

static BOOL ChatAllowed(NSString *thread, NSString *title) {
    NSString *tu = JIDUser(thread);
    NSDictionary *allow = AllowMap();
    for (NSString *k in allow) {
        if (tu && [JIDUser(k) isEqualToString:tu]) return YES;
        NSString *name = allow[k];
        if (title.length && name.length && ([title isEqualToString:name] || [title rangeOfString:name].location != NSNotFound)) return YES;
    }
    return NO;
}

BOOL AZAFocusShouldSuppress(NSString *threadId, NSString *title) {
    if (!AZAFocusActiveNow()) return NO;
    if (!threadId.length && !title.length) return NO;        // no identificable: dejar pasar
    BOOL allowed = ChatAllowed(threadId, title);
    static dispatch_once_t once; dispatch_once(&once, ^{ AZALog(@"🎯 concentración: filtrando (thread=%@ title=%@ permitido=%d)", threadId, title, allowed); });
    return !allowed;
}

#pragma mark - Selector de hora

@interface AZATimePickVC : UIViewController
@property (nonatomic, copy) void (^onDone)(NSInteger minutes);
@property (nonatomic) NSInteger minutes;
@end
@implementation AZATimePickVC {
    UIDatePicker *_p;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [AZATheme background];
    _p = [UIDatePicker new];
    _p.datePickerMode = UIDatePickerModeTime;
    _p.preferredDatePickerStyle = UIDatePickerStyleWheels;
    _p.translatesAutoresizingMaskIntoConstraints = NO;
    NSDate *base = [NSCalendar.currentCalendar dateBySettingHour:self.minutes / 60 minute:self.minutes % 60 second:0 ofDate:NSDate.date options:0];
    if (base) _p.date = base;
    [self.view addSubview:_p];
    [NSLayoutConstraint activateConstraints:@[
        [_p.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_p.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
    ]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
}
- (void)done {
    NSDateComponents *c = [NSCalendar.currentCalendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:_p.date];
    if (self.onDone) self.onDone(c.hour * 60 + c.minute);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Pantalla

@implementation AZAFocusController { NSTimer *_tick; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Modo concentración", @"Focus mode");
    [AZATheme styleTable:self.tableView];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }

// weekday de NSCalendar: Dom=1..Sáb=7. Mostramos Lun..Dom.
- (NSArray<NSNumber *> *)weekdays { return @[@2, @3, @4, @5, @6, @7, @1]; }
- (NSString *)dayName:(NSInteger)wd { return @[@"", T(@"Domingo", @"Sunday"), T(@"Lunes", @"Monday"), T(@"Martes", @"Tuesday"), T(@"Miércoles", @"Wednesday"), T(@"Jueves", @"Thursday"), T(@"Viernes", @"Friday"), T(@"Sábado", @"Saturday")][wd]; }
- (NSString *)hhmm:(NSInteger)m { return [NSString stringWithFormat:@"%02ld:%02ld", (long)(m / 60), (long)(m % 60)]; }
- (NSArray<NSString *> *)allowKeys { return [AllowMap().allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) {
    return [(AllowMap()[x] ?: x) localizedCaseInsensitiveCompare:(AllowMap()[y] ?: y)]; }]; }

// 0: activar ahora | 1: programar (toggle) | 2: días | 3: hora | 4: permitidos
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 5; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0 || s == 1) return 1;
    if (s == 2) return [self weekdays].count;
    if (s == 3) return 2;
    return MAX(1, (NSInteger)[self allowKeys].count);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? T(@"Programar", @"Schedule") : s == 2 ? T(@"Días", @"Days") : s == 3 ? T(@"Hora", @"Time") : s == 4 ? T(@"Personas permitidas", @"Allowed people") : nil;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return AZAFocusActiveNow() ? T(@"Activo: solo te llegan las personas permitidas.", @"Active: only allowed people get through.") : T(@"Cuando está activo, solo te llegan las notificaciones de las personas permitidas.", @"When active, only allowed people's notifications get through.");
    if (s == 3) return T(@"Si la hora de inicio y fin son iguales, aplica todo el día.", @"If start and end are equal, it applies all day.");
    if (s == 4) return T(@"Mantén presionada la foto de un contacto en la lista para permitirlo aquí.", @"Long-press a contact's photo in the list to allow them here.");
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        c.textLabel.text = T(@"Activar ahora", @"Turn on now");
        c.accessoryView = [self switchFor:kOn];
    } else if (ip.section == 1) {
        c.textLabel.text = T(@"Programar automáticamente", @"Schedule automatically");
        c.accessoryView = [self switchFor:kSched];
    } else if (ip.section == 2) {
        NSInteger wd = [self weekdays][ip.row].integerValue;
        c.textLabel.text = [self dayName:wd];
        NSArray *days = [D() arrayForKey:kDays];
        c.accessoryType = [days containsObject:@(wd)] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (ip.section == 3) {
        c.textLabel.text = ip.row == 0 ? T(@"Desde", @"From") : T(@"Hasta", @"To");
        c.detailTextLabel.text = [self hhmm:[D() integerForKey:(ip.row == 0 ? kFrom : kTo)]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else {
        NSArray *k = [self allowKeys];
        if (k.count == 0) {
            c.textLabel.text = T(@"Nadie todavía", @"Nobody yet");
            c.detailTextLabel.text = nil;
        } else {
            NSString *jid = k[ip.row];
            c.textLabel.text = AllowMap()[jid];
        }
    }
    return c;
}
- (UISwitch *)switchFor:(NSString *)key {
    UISwitch *sw = [UISwitch new];
    sw.onTintColor = [AZATheme accent];
    [sw setOn:[D() boolForKey:key]];
    objc_setAssociatedObject(sw, "azakey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [sw addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
    return sw;
}
- (void)flip:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "azakey");
    [D() setBool:sw.isOn forKey:key];
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 2) {
        NSInteger wd = [self weekdays][ip.row].integerValue;
        NSMutableArray *days = [([D() arrayForKey:kDays] ?: @[]) mutableCopy];
        if ([days containsObject:@(wd)]) [days removeObject:@(wd)]; else [days addObject:@(wd)];
        [D() setObject:days forKey:kDays];
        [self.tableView reloadData];
    } else if (ip.section == 3) {
        NSString *key = ip.row == 0 ? kFrom : kTo;
        AZATimePickVC *vc = [AZATimePickVC new];
        vc.title = ip.row == 0 ? T(@"Desde", @"From") : T(@"Hasta", @"To");
        vc.minutes = [D() integerForKey:key];
        __weak typeof(self) ws = self;
        vc.onDone = ^(NSInteger m) { [D() setInteger:m forKey:key]; [ws.tableView reloadData]; };
        [self.navigationController pushViewController:vc animated:YES];
    }
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 4 && [self allowKeys].count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete || ip.section != 4) return;
    NSArray *k = [self allowKeys]; if (ip.row >= (NSInteger)k.count) return;
    AZAFocusSetAllowed(k[ip.row], nil, NO);
    [self.tableView reloadData];
}
@end
