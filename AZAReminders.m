#import "AZAReminders.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <UserNotifications/UserNotifications.h>

// =====================================================================
// AZAWhats — Recordatorios (aza_reminders)
// Cumpleaños, recordatorios de clientes y tareas que se repiten. Cada uno programa una
// notificación LOCAL con UNCalendarNotificationTrigger, así que suena aunque WhatsApp esté
// cerrado (no viene del servidor, la pone el propio teléfono). Todo se guarda en el dispositivo.
// =====================================================================

static NSUserDefaults *RD(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *const kRem = @"aza_reminders";
static NSString *RT(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

static NSArray<NSDictionary *> *LoadRems(void) { return [RD() arrayForKey:kRem] ?: @[]; }
static void SaveRems(NSArray *a) { [RD() setObject:a forKey:kRem]; }

static NSString *RemEmoji(NSInteger kind) { return kind == 1 ? @"🎂" : (kind == 2 ? @"💼" : @"⏰"); }
static NSString *RepeatName(NSInteger r) {
    return @[RT(@"Una vez", @"Once"), RT(@"Cada día", @"Daily"), RT(@"Cada semana", @"Weekly"), RT(@"Cada mes", @"Monthly"), RT(@"Cada año", @"Yearly")][MIN(4, MAX(0, r))];
}
static NSString *KindName(NSInteger k) {
    return @[RT(@"Tarea", @"Task"), RT(@"Cumpleaños", @"Birthday"), RT(@"Cliente", @"Client")][MIN(2, MAX(0, k))];
}
static NSString *RemReqId(NSString *rid) { return [@"aza_rem_" stringByAppendingString:rid ?: @""]; }

static void ScheduleRem(NSDictionary *r) {
    NSString *rid = r[@"id"]; if (!rid.length) return;
    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
    NSInteger kind = [r[@"kind"] integerValue];
    c.title = [NSString stringWithFormat:@"%@ %@", RemEmoji(kind), [r[@"title"] length] ? r[@"title"] : RT(@"Recordatorio", @"Reminder")];
    NSString *contact = r[@"contact"];
    if (contact.length) c.body = contact;
    c.sound = [UNNotificationSound defaultSound];
    NSInteger rep = [r[@"repeat"] integerValue];
    BOOL repeats = rep != 0;
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:[r[@"date"] doubleValue]];
    NSCalendarUnit u;
    switch (rep) {
        case 1: u = NSCalendarUnitHour | NSCalendarUnitMinute; break;
        case 2: u = NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute; break;
        case 3: u = NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute; break;
        case 4: u = NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute; break;
        default: u = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute; break;
    }
    NSDateComponents *comp = [NSCalendar.currentCalendar components:u fromDate:d];
    UNCalendarNotificationTrigger *trig = [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:comp repeats:repeats];
    UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:RemReqId(rid) content:c trigger:trig];
    [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:req withCompletionHandler:nil];
}
static void UnscheduleRem(NSString *rid) {
    [[UNUserNotificationCenter currentNotificationCenter] removePendingNotificationRequestsWithIdentifiers:@[RemReqId(rid)]];
}

__attribute__((constructor)) static void AZARemindersLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{      // reprogramar para quedar consistentes tras actualizar/reiniciar
        for (NSDictionary *r in LoadRems()) ScheduleRem(r);
    });
}

#pragma mark - Editar un recordatorio

@interface AZAReminderEditController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *rem;
@property (nonatomic, copy) void (^onSave)(NSDictionary *);
@end
@implementation AZAReminderEditController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = RT(@"Recordatorio", @"Reminder");
    [AZATheme styleTable:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(doSave)];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 5; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    NSDictionary *r = self.rem;
    switch (ip.row) {
        case 0: c.textLabel.text = RT(@"Título", @"Title"); c.detailTextLabel.text = [r[@"title"] length] ? r[@"title"] : RT(@"Toca para escribir", @"Tap to write"); break;
        case 1: { c.textLabel.text = RT(@"Fecha y hora", @"Date & time");
            NSDate *d = [NSDate dateWithTimeIntervalSince1970:[r[@"date"] doubleValue]];
            c.detailTextLabel.text = [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]; break; }
        case 2: c.textLabel.text = RT(@"Repetir", @"Repeat"); c.detailTextLabel.text = RepeatName([r[@"repeat"] integerValue]); break;
        case 3: c.textLabel.text = RT(@"Tipo", @"Type"); c.detailTextLabel.text = KindName([r[@"kind"] integerValue]); break;
        case 4: c.textLabel.text = RT(@"Contacto", @"Contact"); c.detailTextLabel.text = [r[@"contact"] length] ? r[@"contact"] : RT(@"Opcional", @"Optional"); break;
    }
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    switch (ip.row) {
        case 0: [self text:RT(@"Título", @"Title") key:@"title"]; break;
        case 1: [self pickDate]; break;
        case 2: [self sheet:RT(@"Repetir", @"Repeat") options:@[RepeatName(0), RepeatName(1), RepeatName(2), RepeatName(3), RepeatName(4)] key:@"repeat"]; break;
        case 3: [self sheet:RT(@"Tipo", @"Type") options:@[KindName(0), KindName(1), KindName(2)] key:@"kind"]; break;
        case 4: [self text:RT(@"Contacto", @"Contact") key:@"contact"]; break;
    }
}
- (void)text:(NSString *)title key:(NSString *)k {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = self.rem[k]; }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        self.rem[k] = wa.textFields.firstObject.text ?: @""; [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:RT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)sheet:(NSString *)title options:(NSArray *)o key:(NSString *)k {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger i = 0; i < (NSInteger)o.count; i++) [a addAction:[UIAlertAction actionWithTitle:o[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        self.rem[k] = @(i); [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:RT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)pickDate {
    UIViewController *vc = [UIViewController new];
    vc.title = RT(@"Fecha y hora", @"Date & time");
    vc.view.backgroundColor = [AZATheme background];
    UIDatePicker *dp = [[UIDatePicker alloc] init];
    dp.datePickerMode = UIDatePickerModeDateAndTime;
    if (@available(iOS 14, *)) dp.preferredDatePickerStyle = UIDatePickerStyleInline;
    dp.date = [NSDate dateWithTimeIntervalSince1970:[self.rem[@"date"] doubleValue]];
    [dp addTarget:self action:@selector(dateChanged:) forControlEvents:UIControlEventValueChanged];
    dp.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:dp];
    [NSLayoutConstraint activateConstraints:@[
        [dp.topAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.topAnchor constant:16],
        [dp.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:12],
        [dp.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-12],
    ]];
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)dateChanged:(UIDatePicker *)dp { self.rem[@"date"] = @(dp.date.timeIntervalSince1970); }
- (void)doSave {
    if (![self.rem[@"title"] length]) self.rem[@"title"] = RT(@"Recordatorio", @"Reminder");
    if (self.onSave) self.onSave(self.rem);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Lista de recordatorios

@implementation AZARemindersController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = RT(@"Recordatorios", @"Reminders");
    [AZATheme styleTable:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    // Pedir permiso de avisos por si acaso (WhatsApp normalmente ya lo tiene)
    [[UNUserNotificationCenter currentNotificationCenter] requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound) completionHandler:^(BOOL granted, NSError *e) {}];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return RT(@"Suenan aunque WhatsApp esté cerrado. Para cumpleaños, usa 'Cada año'.", @"They ring even when WhatsApp is closed. For birthdays, use 'Yearly'.");
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)LoadRems().count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *rs = LoadRems();
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (rs.count == 0) {
        c.textLabel.text = RT(@"Sin recordatorios", @"No reminders");
        c.detailTextLabel.text = RT(@"Toca + para agregar uno", @"Tap + to add one");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *r = rs[ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"%@ %@", RemEmoji([r[@"kind"] integerValue]), r[@"title"]];
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:[r[@"date"] doubleValue]];
    NSString *when = [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
    NSString *rep = [r[@"repeat"] integerValue] ? [@" · " stringByAppendingString:RepeatName([r[@"repeat"] integerValue])] : @"";
    NSString *who = [r[@"contact"] length] ? [@" · " stringByAppendingString:r[@"contact"]] : @"";
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@%@", when, rep, who];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *rs = LoadRems();
    if (rs.count == 0) { [self add]; return; }
    [self editRem:[rs[ip.row] mutableCopy]];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return LoadRems().count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    NSMutableArray *rs = [LoadRems() mutableCopy];
    if (ip.row >= (NSInteger)rs.count) return;
    UnscheduleRem(rs[ip.row][@"id"]);
    [rs removeObjectAtIndex:ip.row];
    SaveRems(rs);
    [self.tableView reloadData];
}
- (void)add {
    NSMutableDictionary *r = [@{ @"id": [NSUUID UUID].UUIDString, @"title": @"", @"date": @([NSDate dateWithTimeIntervalSinceNow:3600].timeIntervalSince1970), @"repeat": @0, @"kind": @0, @"contact": @"" } mutableCopy];
    [self editRem:r];
}
- (void)editRem:(NSMutableDictionary *)r {
    AZAReminderEditController *e = [AZAReminderEditController new];
    e.rem = r;
    e.onSave = ^(NSDictionary *saved) {
        NSMutableArray *rs = [LoadRems() mutableCopy];
        NSInteger idx = -1;
        for (NSInteger i = 0; i < (NSInteger)rs.count; i++) if ([rs[i][@"id"] isEqual:saved[@"id"]]) { idx = i; break; }
        if (idx >= 0) rs[idx] = saved; else [rs addObject:saved];
        SaveRems(rs);
        UnscheduleRem(saved[@"id"]);
        ScheduleRem(saved);
    };
    [self.navigationController pushViewController:e animated:YES];
}
@end
