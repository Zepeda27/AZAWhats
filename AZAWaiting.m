#import "AZAWaiting.h"
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZADB.h"
#import "AZATabs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Te esperan
// Mira quién habló de último en cada chat personal. Sale de lo que ya está en el teléfono:
// no pregunta nada a WhatsApp, no marca nada como leído y nadie se entera.
//  · No cuentan los cierres ("ok", "gracias", un sticker): ahí nadie espera.
//  · Las preguntas van primero.
//  · No salen grupos, archivados, bloqueados, bots ni números de empresas (bancos, códigos).
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kDone = @"aza_wait_done", *const kNever = @"aza_wait_never", *const kBell = @"aza_wait_bell";
static NSString *const kAlert = @"aza.wait.", *const kTab = @"aza.waiting";
static const double kDays = 30, kMine = 14;                        // hasta dónde se mira: los suyos, los míos

@interface AZAWait : NSObject
@property (nonatomic, strong) AZAChat *chat;
@property (nonatomic) long long pk;
@property (nonatomic) BOOL mine, ask, open;                        // mine: hablé yo de último; ask: hay una pregunta; open: algo que contestar
@property (nonatomic) NSInteger count;                             // mensajes seguidos sin respuesta
@property (nonatomic) double first, last;                          // segundos desde 2001
@property (nonatomic, copy) NSString *text;
@end
@implementation AZAWait @end

#pragma mark - Qué dice un mensaje

static NSArray<NSString *> *AZAWords(NSString *s) {
    s = [s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:[NSLocale localeWithLocaleIdentifier:@"es"]];
    NSMutableArray *w = [NSMutableArray array];
    for (NSString *x in [s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if ([x hasPrefix:@"http"] || [x hasPrefix:@"www."]) { [w addObject:@"·"]; continue; }        // un enlace: no es cierre, y su "?" no es pregunta
        for (NSString *y in [x componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) if (y.length) [w addObject:y];
    }
    return w;
}
static BOOL AZAIsQuestion(NSString *s) {
    for (NSString *x in [s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
        if (![x hasPrefix:@"http"] && ![x hasPrefix:@"www."] && [x rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?¿"]].location != NSNotFound) return YES;
    static NSSet *open; static dispatch_once_t once;               // casi nadie pone los signos
    dispatch_once(&once, ^{ open = [NSSet setWithArray:[@"cuanto cuantos cuanta cuantas donde adonde quien quienes cual cuales puedes podes podrias tienes tenes tendras vienes venis quieres queres what where who why how can could" componentsSeparatedByString:@" "]]; });
    NSArray *w = AZAWords(s);
    return w.count > 1 && [open containsObject:w[0]];
}
static BOOL AZACloses(NSString *s) {                               // "ok gracias", "jajaja", 👍
    static NSSet *end, *who; static dispatch_once_t once;
    dispatch_once(&once, ^{ who = [NSSet setWithArray:[@"hermano hermana bro amigo amiga amor mi vida cielo jefe jefa don dona senor senora primo prima mama papa hijo hija tio tia man" componentsSeparatedByString:@" "]];
                            end = [NSSet setWithArray:[@"ok okay okey oki okis k va vale dale listo lista gracias muchas mil de nada bueno buena bien muy ya si no simon perfecto excelente genial super claro entendido enterado igual igualmente saludos bendiciones amen buenas buenos noches dias tardes feliz dia noche adios chao bye hasta luego manana nos vemos cuidate descansa te quiero amo tambien hecho sale thanks thank you yes yeah yep nope no problem great good night sure done cool see lol" componentsSeparatedByString:@" "]]; });
    NSArray *w = AZAWords(s);
    if (w.count > 5) return NO;
    BOOL any = !w.count;                                           // sin palabras: solo hay emojis
    for (NSString *x in w) {
        NSString *y = x;                                           // "okkk", "siii"
        while (y.length > 2 && [y characterAtIndex:y.length - 1] == [y characterAtIndex:y.length - 2]) y = [y substringToIndex:y.length - 1];
        if ([end containsObject:x] || [end containsObject:y] || [x hasPrefix:@"jaj"] || [x hasPrefix:@"jej"] || [x hasPrefix:@"jij"] || [x hasPrefix:@"hah"]) any = YES;
        else if (![who containsObject:x]) return NO;               // "gracias hermano" cierra; "hermano" solo, llama
    }
    return any;
}
static NSString *AZAKind(int type) {
    switch (type) {
        case 1: return T(@"📷 Foto", @"📷 Photo");
        case 2: case 11: return T(@"🎬 Video", @"🎬 Video");
        case 3: return T(@"🎤 Nota de voz", @"🎤 Voice note");
        case 4: return T(@"👤 Contacto", @"👤 Contact");
        case 5: return T(@"📍 Ubicación", @"📍 Location");
        case 8: return T(@"📄 Documento", @"📄 Document");
        case 15: return T(@"Sticker", @"Sticker");
        case 38: case 39: return T(@"① Una sola vez", @"① View once");
        default: return T(@"Mensaje", @"Message");
    }
}

#pragma mark - Leer

// Fuera del hilo principal. Un AZAWait por chat, sin su AZAChat todavía.
#define SKIP "(6, 10, 14)"
static NSArray<AZAWait *> *AZAWaitScan(void) {
    NSMutableArray<AZAWait *> *out = [NSMutableArray array];
    sqlite3 *db = AZADBOpen();
    if (!db) return out;
    if (AZAColumns(db, @"ZWAMESSAGE", @[@"ZCHATSESSION", @"ZISFROMME", @"ZMESSAGETYPE", @"ZMESSAGEDATE", @"ZTEXT"]) && AZAColumns(db, @"ZWACHATSESSION", @[@"ZSESSIONTYPE"])) {
        double cut = NSDate.date.timeIntervalSinceReferenceDate - kDays * 86400;
        static long long from = -1;                                // desde qué mensaje mirar: se busca una vez y lo demás es rápido
        if (from < 0) {
            __block long long f = 0;
            AZARows(db, [NSString stringWithFormat:@"SELECT MIN(Z_PK) FROM ZWAMESSAGE WHERE ZMESSAGEDATE > %f", cut], ^(sqlite3_stmt *s) { f = sqlite3_column_int64(s, 0); });
            from = f;
        }
        static NSString *arch;
        if (!arch) arch = AZAColumns(db, @"ZWACHATSESSION", @[@"ZARCHIVED"]) ? @" AND IFNULL(ZARCHIVED, 0) = 0" : @"";
        __block AZAWait *now = nil;
        __block BOOL ended = NO;
        AZARows(db, [NSString stringWithFormat:@"SELECT m.ZCHATSESSION, m.ZISFROMME, m.ZMESSAGETYPE, m.ZMESSAGEDATE, substr(m.ZTEXT, 1, 400) FROM ZWAMESSAGE m "
                     "WHERE m.Z_PK >= %lld AND m.ZMESSAGEDATE > %f AND m.ZMESSAGETYPE NOT IN " SKIP " AND +m.ZCHATSESSION IN (SELECT Z_PK FROM ZWACHATSESSION WHERE ZSESSIONTYPE = 0%@) "
                     "ORDER BY m.ZCHATSESSION, m.ZMESSAGEDATE DESC, m.Z_PK DESC", from, cut, arch], ^(sqlite3_stmt *s) {
            long long pk = sqlite3_column_int64(s, 0);
            BOOL mine = sqlite3_column_int(s, 1) != 0;
            if (!now || now.pk != pk) {                            // el último de ese chat
                now = [AZAWait new]; now.pk = pk; now.mine = mine; now.last = sqlite3_column_double(s, 3);
                [out addObject:now];
                ended = NO;
            } else if (ended || mine != now.mine) { ended = YES; return; }       // aquí ya había hablado el otro
            int type = sqlite3_column_int(s, 2);
            NSString *text = AZAText8(s, 4);
            now.count++;
            now.first = sqlite3_column_double(s, 3);
            BOOL ask = text && AZAIsQuestion(text), closes = type == 15 || (type == 0 && (!text || AZACloses(text)));
            if (now.count == 1) now.open = !closes;                // cuenta el último: "ok gracias" cierra lo de antes…
            if (ask && !now.ask) { now.ask = YES; now.text = text; }                        // …menos una pregunta sin contestar
            if (!now.text || (!now.ask && now.count == 1)) now.text = text ?: AZAKind(type);
        });
    }
    sqlite3_close(db);
    NSMutableArray *keep = [NSMutableArray array];
    for (AZAWait *w in out) if (w.open || w.ask) [keep addObject:w];
    return keep;
}
static dispatch_queue_t AZAWaitQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("aza.waiting", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return q;
}

@interface NSObject (AZAWaiting)
- (BOOL)isMessageYourself;
- (BOOL)isBotChat;
- (BOOL)isEnterpriseChat;
@end
static BOOL AZASays(id o, SEL s) { return [o respondsToSelector:s] && ((BOOL (*)(id, SEL))[o methodForSelector:s])(o, s); }

// Contesta en el hilo principal: los que esperan y los que esperas, ya filtrados
// quick: para el numerito de la barra; no vuelve a pedir la lista de chats cada vez
static void AZAWaitLoad(BOOL quick, void (^done)(NSArray<AZAWait *> *them, NSArray<AZAWait *> *me)) {
    dispatch_async(AZAWaitQueue(), ^{
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        NSArray<AZAWait *> *all = AZAWaitScan();
        double took = CFAbsoluteTimeGetCurrent() - t0;
        dispatch_async(dispatch_get_main_queue(), ^{
            static NSMutableDictionary<NSNumber *, AZAChat *> *chats; static CFAbsoluteTime when;
            if (!chats.count || !quick || t0 - when > 600) {
                chats = [NSMutableDictionary dictionary]; when = t0;
                for (AZAChat *c in all.count ? AZAChatList() : @[]) chats[@(c.pk)] = c;
            }
            NSDictionary *seen = [PREFS dictionaryForKey:kDone];
            NSArray *never = [PREFS arrayForKey:kNever];
            double now = NSDate.date.timeIntervalSinceReferenceDate;
            NSMutableArray *them = [NSMutableArray array], *me = [NSMutableArray array];
            for (AZAWait *w in all) {
                AZAChat *c = chats[@(w.pk)];
                if (!c || [never containsObject:c.jid]) continue;
                if ([seen[c.jid] doubleValue] >= w.last) continue;
                if (w.mine && (now - w.last < 3600 || now - w.last > kMine * 86400)) continue;     // recién escrito, o ya fue
                if (AZASays(c.session, @selector(isMessageYourself)) || AZASays(c.session, @selector(isBotChat)) || AZASays(c.session, @selector(isEnterpriseChat))) continue;
                w.chat = c;
                [(w.mine ? me : them) addObject:w];
            }
            [them sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"first" ascending:YES]]];        // el que más lleva, arriba
            [me sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"last" ascending:YES]]];
            if (!quick) AZALog(@"🙋 te esperan %lu, esperas a %lu (de %lu, %.2f s)", (unsigned long)them.count, (unsigned long)me.count, (unsigned long)all.count, took);
            done(them, me);
        });
    });
}

#pragma mark - Recordatorios y numerito

static void AZABellSet(NSString *jid, NSDictionary *b) {
    NSMutableDictionary *d = [[PREFS dictionaryForKey:kBell] mutableCopy] ?: [NSMutableDictionary dictionary];
    d[jid] = b;
    [PREFS setObject:d forKey:kBell];
}
static NSDate *AZABell(NSString *jid) {
    NSDate *d = [PREFS dictionaryForKey:kBell][jid][@"when"];
    return [d isKindOfClass:NSDate.class] && d.timeIntervalSinceNow > 0 ? d : nil;
}
// Si ya le contestaste, el recordatorio sobra
static void AZABellCheck(void) {
    NSDictionary<NSString *, NSDictionary *> *bells = [PREFS dictionaryForKey:kBell];
    if (!bells.count) return;
    UIApplication *app = UIApplication.sharedApplication;
    __block UIBackgroundTaskIdentifier task = [app beginBackgroundTaskWithExpirationHandler:^{ [app endBackgroundTask:task]; task = UIBackgroundTaskInvalid; }];
    dispatch_async(AZAWaitQueue(), ^{
        NSMutableArray *gone = [NSMutableArray array];
        sqlite3 *db = AZADBOpen();
        for (NSString *jid in bells) {
            NSDictionary *b = bells[jid];
            if ([b[@"when"] timeIntervalSinceNow] < 0) { [gone addObject:jid]; continue; }
            if (db) AZARows(db, [NSString stringWithFormat:@"SELECT 1 FROM ZWAMESSAGE WHERE ZCHATSESSION = %lld AND ZISFROMME = 1 AND ZMESSAGEDATE > %f AND ZMESSAGETYPE NOT IN " SKIP " LIMIT 1",
                                 [b[@"pk"] longLongValue], [b[@"last"] doubleValue]], ^(sqlite3_stmt *s) { [gone addObject:jid]; AZAUnremind([kAlert stringByAppendingString:jid]); });
        }
        sqlite3_close(db);
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSString *jid in gone) if ([[PREFS dictionaryForKey:kBell][jid] isEqual:bells[jid]]) AZABellSet(jid, nil);
            if (task != UIBackgroundTaskInvalid) { [app endBackgroundTask:task]; task = UIBackgroundTaskInvalid; }
        });
    });
}

static void AZAWaitBadge(void) {
    static CFAbsoluteTime last = 0;
    if (!AZATabsHas(kTab) || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (CFAbsoluteTimeGetCurrent() - last < 10) return;
    last = CFAbsoluteTimeGetCurrent();
    AZAWaitLoad(YES, ^(NSArray *them, NSArray *me) { AZATabsBadge(kTab, them.count); });
}

__attribute__((constructor)) static void AZAWaitingStart(void) {
    AZAOnAlert(kAlert, ^(NSDictionary *info) { AZAOpenChat(info[@"jid"], info[@"other"], nil); });
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{      // que WhatsApp termine de recibir
            AZAWaitBadge();
            static NSTimer *tick;                                  // mientras se usa: que baje al ir contestando
            if (!tick) tick = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) { AZAWaitBadge(); }];
        });
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { AZABellCheck(); }];
}

#pragma mark - Pantalla

@implementation AZAWaitingController { NSArray<AZAWait *> *_them, *_me; NSArray<NSArray *> *_parts; UISegmentedControl *_side; BOOL _ready; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Te esperan", @"Waiting for you");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 74;
    _side = [[UISegmentedControl alloc] initWithItems:@[T(@"Te esperan", @"Waiting for you"), T(@"Esperas tú", @"You're waiting")]];
    _side.selectedSegmentIndex = 0;
    [_side addTarget:self action:@selector(sort) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = _side;
    UIRefreshControl *r = [UIRefreshControl new];
    [r addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = r;
    [self load];
}
- (void)load {
    __weak typeof(self) me = self;
    AZABellCheck();
    AZAWaitLoad(NO, ^(NSArray *them, NSArray *mine) {
        AZATabsBadge(kTab, them.count);
        [me got:them mine:mine];
    });
}
- (void)got:(NSArray *)them mine:(NSArray *)mine {
    _them = them; _me = mine; _ready = YES;
    [self.refreshControl endRefreshing];
    [self sort];
}
- (void)sort {
    NSArray<AZAWait *> *all = _side.selectedSegmentIndex ? _me : _them;
    for (int i = 0; i < 2; i++) {
        NSUInteger n = (i ? _me : _them).count;
        NSString *name = i ? T(@"Esperas tú", @"You're waiting") : T(@"Te esperan", @"Waiting for you");
        [_side setTitle:n ? [NSString stringWithFormat:@"%@ · %lu", name, (unsigned long)n] : name forSegmentAtIndex:i];
    }
    [_side sizeToFit];
    NSArray *ask = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"ask == YES"]], *rest = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"ask == NO"]];
    NSMutableArray *p = [NSMutableArray array];
    if (ask.count) [p addObject:@[_side.selectedSegmentIndex ? T(@"Preguntaste algo", @"You asked something") : T(@"Te preguntaron algo", @"They asked you something"), ask]];
    if (rest.count) [p addObject:@[T(@"Sin respuesta", @"No reply yet"), rest]];
    _parts = p;
    [self.tableView reloadData];
}
- (AZAWait *)at:(NSIndexPath *)ip { return ip.section < (NSInteger)_parts.count ? _parts[ip.section][1][ip.row] : nil; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return MAX(1, _parts.count); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _parts.count ? [_parts[s][1] count] : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _parts.count ? _parts[s][0] : nil; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!_ready || s != MAX(1, (NSInteger)_parts.count) - 1) return nil;
    return _side.selectedSegmentIndex
        ? T(@"Lo que escribiste en las últimas dos semanas y nadie contestó.", @"What you wrote in the last two weeks with no reply.")
        : T(@"Desliza una fila para quitarla o para que te lo recuerde. Mirar aquí no marca nada como leído. No salen grupos, archivados, bloqueados ni empresas, y un \"ok\" o un sticker no cuenta como pendiente.",
            @"Swipe a row to clear it or get a reminder. Looking here doesn't mark anything as read. Groups, archived, locked and company chats are left out, and an \"ok\" or a sticker doesn't count.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    AZAWait *w = [self at:ip];
    if (!w) {
        if (!_ready) return AZACardTitle(T(@"Buscando…", @"Looking…"), nil);
        return _side.selectedSegmentIndex ? AZACardTitle(T(@"Todos te contestaron 👌", @"Everyone replied 👌"), nil)
                                          : AZACardTitle(T(@"Estás al día 🎉", @"You're all caught up 🎉"), T(@"Nadie está esperando que le contestes.", @"Nobody is waiting for your reply."));
    }
    double age = NSDate.date.timeIntervalSinceReferenceDate - (w.mine ? w.last : w.first);
    UILabel *name = AZAText(w.chat.name, 16, UIFontWeightSemibold, UIColor.labelColor), *text = AZAText([w.text stringByReplacingOccurrencesOfString:@"\n" withString:@" "], 14, UIFontWeightRegular, UIColor.secondaryLabelColor);
    name.numberOfLines = 1; text.numberOfLines = 2;
    [name setContentCompressionResistancePriority:200 forAxis:UILayoutConstraintAxisHorizontal];
    NSMutableArray *head = [NSMutableArray arrayWithObject:name];
    if (w.count > 1) [head addObject:AZABadge([NSString stringWithFormat:@"%ld", (long)w.count], [AZATheme accent])];
    if (AZABell(w.chat.jid)) {
        UIImageView *b = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"bell.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12]]];
        b.tintColor = [AZATheme accent]; b.accessibilityLabel = T(@"Con recordatorio", @"Reminder set");
        AZAKeep(b);
        [head addObject:b];
    }
    UIView *fill = [UIView new];
    [fill setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    [head addObject:fill];
    UILabel *ago = AZAText(AZASpan(age), 13, UIFontWeightSemibold, w.mine ? UIColor.secondaryLabelColor : age > 86400 ? UIColor.systemRedColor : age > 6 * 3600 ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor);
    AZAKeep(ago);
    [head addObject:ago];
    UITableViewCell *c = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(w.chat.face, NO, 46),
        AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAStack(UILayoutConstraintAxisHorizontal, 6, head), text])]), 10);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    AZAWait *w = [self at:ip];
    if (w) AZAOpenChat(w.chat.jid, w.chat.other, nil);
}

#pragma mark Quitar y recordar

- (void)drop:(AZAWait *)w {
    NSPredicate *p = [NSPredicate predicateWithBlock:^BOOL(AZAWait *x, NSDictionary *b) { return x != w; }];
    _them = [_them filteredArrayUsingPredicate:p]; _me = [_me filteredArrayUsingPredicate:p];
    AZATabsBadge(kTab, _them.count);
    if (AZABell(w.chat.jid)) { AZABellSet(w.chat.jid, nil); AZAUnremind([kAlert stringByAppendingString:w.chat.jid]); }
    [self sort];
}
- (void)done:(AZAWait *)w {                                        // hasta que haya un mensaje nuevo
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    double old = NSDate.date.timeIntervalSinceReferenceDate - (kDays + 1) * 86400;
    [[PREFS dictionaryForKey:kDone] enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSNumber *v, BOOL *stop) { if (v.doubleValue > old) d[k] = v; }];
    d[w.chat.jid] = @(w.last);
    [PREFS setObject:d forKey:kDone];
    [self drop:w];
}
- (void)never:(AZAWait *)w {
    [PREFS setObject:[[PREFS arrayForKey:kNever] ?: @[] arrayByAddingObject:w.chat.jid] forKey:kNever];
    [self drop:w];
}
- (void)remind:(AZAWait *)w at:(NSDate *)when {
    AZAAskAlerts(^(BOOL ok) {
        if (!ok) { AZAToast(@"bell.slash", T(@"No te puedo avisar", @"Can't alert you"), T(@"WhatsApp no tiene permiso de notificaciones en los Ajustes del iPhone.", @"WhatsApp has no notification permission in iPhone Settings."), nil); return; }
        AZARemind([kAlert stringByAppendingString:w.chat.jid], w.mine ? T(@"⏳ Sin respuesta todavía", @"⏳ No reply yet") : T(@"🙋 Te están esperando", @"🙋 They're waiting for you"),
                  [NSString stringWithFormat:w.mine ? T(@"Le escribiste a %@. Toca para abrir el chat.", @"You wrote to %@. Tap to open the chat.") : T(@"No le has contestado a %@. Toca para abrir el chat.", @"You haven't replied to %@. Tap to open the chat."), w.chat.name],
                  when, @{ @"jid": w.chat.jid, @"other": w.chat.other ?: w.chat.jid });
        AZABellSet(w.chat.jid, @{ @"when": when, @"pk": @(w.pk), @"last": @(w.last) });
        AZAToast(@"bell.fill", T(@"Te lo recuerdo", @"I'll remind you"), [NSString stringWithFormat:T(@"En %@. Si le contestas antes, no te molesto.", @"In %@. If you reply before then, I won't."), AZASpan(when.timeIntervalSinceNow)], nil);
        [self.tableView reloadData];
    });
}
- (NSArray<NSArray *> *)times {                                    // nombre, cuándo
    NSCalendar *c = NSCalendar.currentCalendar;
    NSDate *now = NSDate.date, *night = [c dateBySettingHour:20 minute:0 second:0 ofDate:now options:0];
    NSDate *next = [c dateBySettingHour:9 minute:0 second:0 ofDate:[c dateByAddingUnit:NSCalendarUnitDay value:1 toDate:now options:0] options:0];
    NSMutableArray *a = [NSMutableArray arrayWithObject:@[T(@"En una hora", @"In an hour"), [now dateByAddingTimeInterval:3600]]];
    if (night.timeIntervalSinceNow > 1800) [a addObject:@[T(@"Hoy a las 8 de la noche", @"Today at 8 PM"), night]];
    if (next) [a addObject:@[T(@"Mañana a las 9", @"Tomorrow at 9 AM"), next]];
    return a;
}
- (void)askWhen:(AZAWait *)w from:(UIView *)v {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Cuándo te lo recuerdo?", @"When should I remind you?") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *o in [self times]) [a addAction:[UIAlertAction actionWithTitle:o[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self remind:w at:o[1]]; }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = v ?: self.view; a.popoverPresentationController.sourceRect = (v ?: self.view).bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    AZAWait *w = [self at:ip];
    if (!w) return nil;
    UIContextualAction *ok = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:T(@"Ya está", @"Done")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { done(YES); [self done:w]; }];
    UIContextualAction *bell = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:T(@"Recordar", @"Remind")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { done(YES); [self askWhen:w from:v]; }];
    ok.image = [UIImage systemImageNamed:@"checkmark"]; ok.backgroundColor = UIColor.systemGreenColor;
    bell.image = [UIImage systemImageNamed:@"bell"]; bell.backgroundColor = UIColor.systemOrangeColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ok, bell]];
}
- (UIContextMenuConfiguration *)tableView:(UITableView *)t contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)p {
    AZAWait *w = [self at:ip];
    if (!w) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *s) {
        UIAction *ok = [UIAction actionWithTitle:T(@"Ya está", @"Done") image:[UIImage systemImageNamed:@"checkmark"] identifier:nil handler:^(UIAction *a) { [self done:w]; }];
        UIAction *bell = [UIAction actionWithTitle:T(@"Recordar", @"Remind") image:[UIImage systemImageNamed:@"bell"] identifier:nil handler:^(UIAction *a) { [self askWhen:w from:nil]; }];
        UIAction *no = [UIAction actionWithTitle:T(@"No mostrar más este chat", @"Never show this chat") image:[UIImage systemImageNamed:@"eye.slash"] identifier:nil handler:^(UIAction *a) { [self never:w]; }];
        no.attributes = UIMenuElementAttributesDestructive;
        return [UIMenu menuWithTitle:@"" children:@[ok, bell, no]];
    }];
}
@end
