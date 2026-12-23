#import "AZACapsule.h"
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Cápsula del tiempo
// Se escribe un mensaje, se elige para quién y qué día se abre. Sellada, ni quien la
// escribió la puede leer antes. Ese día el teléfono avisa y el chat se abre con el mensaje
// puesto: la persona toca enviar. Nada se manda solo (iOS no deja con la app cerrada).
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kStore = @"aza_capsules", *const kChanged = @"AZACapsulesChanged", *const kAlert = @"aza.cap.";
// Cada una: id, jid, other, name, group, text, date (cuándo se abre), made, sealed, used

static NSArray<NSDictionary *> *AZACapsules(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *c in [PREFS arrayForKey:kStore] ?: @[])
        if ([c isKindOfClass:NSDictionary.class] && [c[@"id"] isKindOfClass:NSString.class] && [c[@"text"] isKindOfClass:NSString.class] && [c[@"date"] isKindOfClass:NSDate.class]) [out addObject:c];
    return out;
}
static void AZACapsulePut(NSString *key, NSDictionary *c) {       // nil = borrarla
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *x in AZACapsules()) if (![x[@"id"] isEqual:key]) [all addObject:x];
    if (c) [all addObject:c];
    [PREFS setObject:all forKey:kStore];
    if (!c) AZAUnremind([kAlert stringByAppendingString:key]);
    [NSNotificationCenter.defaultCenter postNotificationName:kChanged object:nil];
}
static BOOL AZAReady(NSDictionary *c) { return [c[@"date"] timeIntervalSinceNow] <= 0; }
static NSString *AZADay(NSDate *d) { return [NSDateFormatter localizedStringFromDate:d dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]; }

static void AZACapsuleOpen(NSString *key) {
    for (NSDictionary *c in AZACapsules()) {
        if (![c[@"id"] isEqual:key]) continue;
        if (!AZAReady(c)) return;                                 // la hora del teléfono cambió: todavía no
        NSMutableDictionary *m = [c mutableCopy]; m[@"used"] = @YES;
        AZACapsulePut(key, m);
        AZALog(@"⌛️ cápsula abierta (escrita hace %.0f días)", -[c[@"made"] timeIntervalSinceNow] / 86400);
        AZAOpenChat(c[@"jid"], c[@"other"], c[@"text"]);
        return;
    }
    AZALog(@"⌛️ cápsula: ya no existe");
}
__attribute__((constructor)) static void AZACapsuleLoad(void) { AZAOnAlert(kAlert, ^(NSDictionary *info) { AZACapsuleOpen(info[@"id"]); }); }

#pragma mark - Escribir una

@interface AZACapsuleEditor : UITableViewController
@property (nonatomic, strong) AZAChat *chat;                      // nueva
@property (nonatomic, copy) NSDictionary *old;                    // o cambiar una sin sellar
@end
@implementation AZACapsuleEditor { UITextView *_tv; UIDatePicker *_when; UISwitch *_seal; NSArray<UITableViewCell *> *_cells; }
- (NSString *)name { return self.chat.name ?: self.old[@"name"] ?: @""; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Cápsula del tiempo", @"Time capsule");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 70;
    self.modalInPresentation = YES;                               // que un deslizón no borre lo escrito
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:T(@"Guardar", @"Save") style:UIBarButtonItemStyleDone target:self action:@selector(save)];

    BOOL group = self.chat ? self.chat.group : [self.old[@"group"] boolValue];
    UITableViewCell *who = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(self.chat.face, group, 40),
        AZAStack(UILayoutConstraintAxisVertical, 1, @[AZAText(T(@"Para", @"To"), 12, UIFontWeightRegular, UIColor.secondaryLabelColor), AZAText(self.name, 17, UIFontWeightSemibold, UIColor.labelColor)])]), 10);

    _tv = [UITextView new];
    _tv.text = self.old[@"text"];
    _tv.font = [UIFont systemFontOfSize:17]; _tv.textColor = UIColor.labelColor; _tv.tintColor = [AZATheme accent];
    _tv.backgroundColor = UIColor.clearColor;
    _tv.textContainerInset = UIEdgeInsetsZero; _tv.textContainer.lineFragmentPadding = 0;
    [_tv.heightAnchor constraintEqualToConstant:150].active = YES;
    UITableViewCell *text = AZACard(AZAStack(UILayoutConstraintAxisVertical, 6, @[AZAText(T(@"Tu mensaje", @"Your message"), 12, UIFontWeightRegular, UIColor.secondaryLabelColor), _tv]), 12);

    _when = [UIDatePicker new];
    _when.datePickerMode = UIDatePickerModeDateAndTime;
    _when.preferredDatePickerStyle = UIDatePickerStyleCompact;
    _when.tintColor = [AZATheme accent];
    _when.locale = [NSLocale localeWithLocaleIdentifier:[[AZATheme language] isEqual:@"en"] ? @"en" : @"es"];
    _when.minimumDate = [NSDate dateWithTimeIntervalSinceNow:120];
    _when.date = self.old[@"date"] ?: [self morning:NSCalendarUnitWeekOfYear];
    AZAKeep(_when);
    NSMutableArray *chips = [NSMutableArray array];
    for (NSArray *o in @[@[@(NSCalendarUnitDay), T(@"Mañana", @"Tomorrow")], @[@(NSCalendarUnitWeekOfYear), T(@"1 semana", @"1 week")],
                         @[@(NSCalendarUnitMonth), T(@"1 mes", @"1 month")], @[@(NSCalendarUnitYear), T(@"1 año", @"1 year")]]) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:o[1] forState:UIControlStateNormal];
        b.tag = [o[0] integerValue];
        b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
        [b setTitleColor:[AZATheme accent] forState:UIControlStateNormal];
        b.backgroundColor = [[AZATheme accent] colorWithAlphaComponent:0.15];
        b.layer.cornerRadius = 16;
        [b.heightAnchor constraintEqualToConstant:32].active = YES;
        [b addTarget:self action:@selector(chip:) forControlEvents:UIControlEventTouchUpInside];
        [chips addObject:b];
    }
    UIStackView *row = AZAStack(UILayoutConstraintAxisHorizontal, 8, chips);
    row.distribution = UIStackViewDistributionFillEqually;
    UIStackView *day = AZAStack(UILayoutConstraintAxisHorizontal, 10, @[AZASymbol(@"calendar", UIColor.labelColor), AZAText(T(@"Se abre", @"Opens"), 16, UIFontWeightSemibold, UIColor.labelColor), _when]);
    UITableViewCell *date = AZACard(AZAStack(UILayoutConstraintAxisVertical, 12, @[day, row]), 12);

    _seal = [UISwitch new];
    _seal.on = !self.old; _seal.onTintColor = [AZATheme accent];
    AZAKeep(_seal);
    UITableViewCell *seal = AZACardRow(@"lock", UIColor.labelColor, T(@"Sellarla", @"Seal it"), UIColor.labelColor, nil,
                                       T(@"Ni tú podrás leerla ni cambiarla hasta ese día.", @"Not even you can read or change it until that day."), @[_seal]);
    _cells = @[who, text, date, seal];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; if (!_tv.text.length) [_tv becomeFirstResponder]; }
- (NSDate *)morning:(NSCalendarUnit)unit {                        // dentro de un día, una semana… a las 9:00
    NSCalendar *c = NSCalendar.currentCalendar;
    NSDate *d = [c dateByAddingUnit:unit value:1 toDate:NSDate.date options:0];
    return [c dateBySettingHour:9 minute:0 second:0 ofDate:d options:0] ?: d;
}
- (void)chip:(UIButton *)b { [_when setDate:[self morning:(NSCalendarUnit)b.tag] animated:YES]; }
- (void)close {
    if (!_tv.text.length || [_tv.text isEqual:self.old[@"text"]]) { [self dismissViewControllerAnimated:YES completion:nil]; return; }
    [self.view endEditing:YES];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Salir sin guardar?", @"Leave without saving?") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Seguir escribiendo", @"Keep writing") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Salir", @"Leave") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self dismissViewControllerAnimated:YES completion:nil]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)say:(NSString *)title {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)save {
    NSString *text = [_tv.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) { [self say:T(@"Escribe el mensaje.", @"Write the message.")]; return; }
    if (_when.date.timeIntervalSinceNow < 30) { [self say:T(@"Elige un día que todavía no llegue.", @"Pick a day in the future.")]; return; }
    [self.view endEditing:YES];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    NSString *key = self.old[@"id"] ?: NSUUID.UUID.UUIDString;
    NSDate *when = _when.date;
    NSMutableDictionary *c = [NSMutableDictionary dictionaryWithDictionary:self.old ?: @{}];
    [c addEntriesFromDictionary:@{ @"id": key, @"name": self.name, @"text": text, @"date": when, @"sealed": @(_seal.on), @"used": @NO }];
    if (!c[@"made"]) c[@"made"] = NSDate.date;
    if (self.chat) { c[@"jid"] = self.chat.jid; c[@"other"] = self.chat.other ?: self.chat.jid; c[@"group"] = @(self.chat.group); }
    AZAAskAlerts(^(BOOL ok) {
        AZACapsulePut(key, c);
        // Sin decir qué dice: el aviso se ve con el teléfono bloqueado
        if (ok) AZARemind([kAlert stringByAppendingString:key], T(@"⌛️ Se abrió tu cápsula del tiempo", @"⌛️ Your time capsule opened"),
                          [NSString stringWithFormat:T(@"Es para %@. Toca para leerla y enviarla.", @"It's for %@. Tap to read and send it."), self.name], when, @{ @"id": key });
        AZALog(@"⌛️ cápsula guardada, se abre en %.1f días", when.timeIntervalSinceNow / 86400);
        [self dismissViewControllerAnimated:YES completion:^{
            if (ok) AZAToast(@"hourglass", T(@"Cápsula guardada", @"Capsule saved"), [NSString stringWithFormat:T(@"Se abre en %@.", @"Opens in %@."), AZASpan(when.timeIntervalSinceNow)], nil);
            else AZAToast(@"bell.slash", T(@"Guardada, pero no te podrá avisar", @"Saved, but it can't alert you"),
                          T(@"WhatsApp no tiene permiso de notificaciones. Ese día búscala en AZAWhats › Mensajes.", @"WhatsApp has no notification permission. Look for it that day in AZAWhats › Messages."), nil);
        }];
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _cells.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip { return _cells[ip.row]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"Ese día te llega un aviso. Al tocarlo se abre el chat con tu mensaje puesto: tú tocas enviar.",
             @"That day you get an alert. Tapping it opens the chat with your message ready: you tap send.");
}
@end

#pragma mark - Lista

@implementation AZACapsulesController { NSArray<NSArray *> *_parts; NSMutableDictionary<NSString *, AZAChat *> *_chats; }   // _parts: @[título, cápsulas]
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Cápsula del tiempo", @"Time capsule");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 70;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    _chats = [NSMutableDictionary dictionary];
    for (AZAChat *c in AZACapsules().count ? AZAChatList() : @[]) _chats[c.jid] = c;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(load) name:kChanged object:nil];
    [self load];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self load]; }
- (void)load {
    NSMutableArray *ready = [NSMutableArray array], *closed = [NSMutableArray array], *used = [NSMutableArray array];
    for (NSDictionary *c in AZACapsules()) [([c[@"used"] boolValue] ? used : AZAReady(c) ? ready : closed) addObject:c];
    NSArray *soon = @[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:YES]], *late = @[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]];
    [ready sortUsingDescriptors:soon]; [closed sortUsingDescriptors:soon]; [used sortUsingDescriptors:late];
    NSMutableArray *p = [NSMutableArray array];
    if (ready.count) [p addObject:@[T(@"Listas para enviar", @"Ready to send"), ready]];
    if (closed.count) [p addObject:@[T(@"Esperando su día", @"Waiting for their day"), closed]];
    if (used.count) [p addObject:@[T(@"Ya abiertas", @"Already opened"), used]];
    _parts = p;
    [self.tableView reloadData];
}
- (void)add {
    __weak typeof(self) me = self;
    [AZAChatPicker from:self title:T(@"¿Para quién es?", @"Who is it for?") groups:YES pick:^(AZAChat *chat) { [me write:chat old:nil]; }];
}
- (void)write:(AZAChat *)chat old:(NSDictionary *)old {
    AZACapsuleEditor *e = [[AZACapsuleEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    e.chat = chat; e.old = old;
    if (chat) _chats[chat.jid] = chat;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:e];
    nav.modalInPresentation = YES;
    [self presentViewController:nav animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return MAX(1, _parts.count); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _parts.count ? [_parts[s][1] count] : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _parts.count ? _parts[s][0] : nil; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == MAX(1, (NSInteger)_parts.count) - 1 ? T(@"Se guardan solo en este teléfono. Si borras WhatsApp, se pierden.", @"Kept only on this phone. If you delete WhatsApp, they're gone.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_parts.count) return AZACardTitle(T(@"Escribe hoy, envía otro día", @"Write today, send another day"),
        T(@"Un cumpleaños, un aniversario, algo para tu yo del próximo año. Toca + para hacer la primera.", @"A birthday, an anniversary, something for next year's you. Tap + to make the first one."));
    NSDictionary *c = _parts[ip.section][1][ip.row];
    BOOL used = [c[@"used"] boolValue], ready = AZAReady(c), sealed = [c[@"sealed"] boolValue];
    NSTimeInterval left = [c[@"date"] timeIntervalSinceNow];
    NSString *info = used || ready ? [NSString stringWithFormat:T(@"La escribiste el %@", @"Written on %@"), [NSDateFormatter localizedStringFromDate:c[@"made"] ?: c[@"date"] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle]]
                                   : [NSString stringWithFormat:T(@"%@ · en %@", @"%@ · in %@"), AZADay(c[@"date"]), AZASpan(left)];
    NSMutableArray *text = [NSMutableArray arrayWithObjects:AZAText(c[@"name"], 16, UIFontWeightSemibold, UIColor.labelColor), AZAText(info, 12, UIFontWeightRegular, UIColor.secondaryLabelColor), nil];
    if (used || ready || !sealed) {
        UILabel *l = AZAText(c[@"text"], 14, UIFontWeightRegular, UIColor.labelColor);
        l.numberOfLines = 2;
        [text addObject:l];
    }
    UIView *mark = ready && !used ? AZABadge(T(@"Abrir", @"Open"), [AZATheme accent]) : AZASymbol(used ? @"lock.open" : sealed ? @"lock.fill" : @"pencil", UIColor.secondaryLabelColor);
    UITableViewCell *cell = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(_chats[c[@"jid"] ?: @""].face, [c[@"group"] boolValue], 44), AZAStack(UILayoutConstraintAxisVertical, 2, text), mark]), 10);
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!_parts.count) { [self add]; return; }
    NSDictionary *c = _parts[ip.section][1][ip.row];
    if (AZAReady(c)) { AZACapsuleOpen(c[@"id"]); return; }
    if (![c[@"sealed"] boolValue]) { [self write:nil old:c]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"Está sellada 🔒", @"It's sealed 🔒")
        message:[NSString stringWithFormat:T(@"Se abre el %@, en %@.", @"Opens on %@, in %@."), AZADay(c[@"date"]), AZASpan([c[@"date"] timeIntervalSinceNow])] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Esperaré", @"I'll wait") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Borrarla", @"Delete it") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { AZACapsulePut(c[@"id"], nil); }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_parts.count) return nil;
    NSString *key = _parts[ip.section][1][ip.row][@"id"];
    return [UISwipeActionsConfiguration configurationWithActions:@[[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:T(@"Borrar", @"Delete")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { done(YES); AZACapsulePut(key, nil); }]]];
}
@end
