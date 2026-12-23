#import "AZAStats.h"
#import "AZABackup.h"
#import "AZAChats.h"
#import "AZACards.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <sqlite3.h>

// =====================================================================
// AZAWhats — Estadísticas del chat (chat_stats)
// Solo se cuentan mensajes: se lee ChatStorage.sqlite en modo lectura, en segundo
// plano, y no se guarda ni se manda nada. Los chats bloqueados no se cuentan.
// (columnas revisadas al abrir: si WhatsApp las cambia, avisa y no enseña nada)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *AZANum(long long n) {
    static NSNumberFormatter *f; static dispatch_once_t o;
    dispatch_once(&o, ^{ f = [NSNumberFormatter new]; f.numberStyle = NSNumberFormatterDecimalStyle; });
    return [f stringFromNumber:@(n)];
}
static NSString *AZADay(double t) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:[AZATheme.language isEqual:@"en"] ? @"en_US" : @"es"];
    f.dateStyle = NSDateFormatterMediumStyle;
    return [f stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:t]];
}

typedef NS_ENUM(NSInteger, AZAType) { AZATypeText, AZATypePhoto, AZATypeVideo, AZATypeAudio, AZATypeSticker, AZATypeDoc, AZATypeOther, AZATypeCount };
static AZAType AZATypeOf(int t) {
    switch (t) {
        case 0: case 7: return AZATypeText;
        case 1: case 38: return AZATypePhoto;                 // 38 y 39: de ver una vez
        case 2: case 11: case 39: return AZATypeVideo;
        case 3: return AZATypeAudio;
        case 15: return AZATypeSticker;
        case 8: return AZATypeDoc;
        default: return AZATypeOther;
    }
}

@interface AZACount : NSObject {
    @public long long total, mine, types[AZATypeCount], hours[24];
}
@property (nonatomic) double first;                            // fecha del primer mensaje; 0 = no hay
@property (nonatomic) long long days, streak, bestCount;       // días con mensajes, seguidos, y el día con más
@property (nonatomic) double best;
@property (nonatomic, copy) NSArray<NSArray *> *people;        // grupos: @[nombre, cuántos]
@property (nonatomic, copy) NSDictionary<NSNumber *, NSNumber *> *perChat;
@end
@implementation AZACount
@end

#pragma mark - Contar (fuera del hilo principal)

// 6 = avisos de WhatsApp (entró, salió…), 10 = cifrado y llamadas perdidas, 14 = eliminados
#define REAL "ZMESSAGETYPE NOT IN (6, 10, 14) AND ZMESSAGEDATE IS NOT NULL"
#define LOCAL "ZMESSAGEDATE + 978307200, 'unixepoch', 'localtime'"

static void AZARows(sqlite3 *db, NSString *sql, void (^row)(sqlite3_stmt *)) {
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &s, NULL) != SQLITE_OK) { AZALog(@"📊 estadísticas: %s", sqlite3_errmsg(db)); return; }
    while (sqlite3_step(s) == SQLITE_ROW) row(s);
    sqlite3_finalize(s);
}
static BOOL AZAColumns(sqlite3 *db, NSString *table, NSArray<NSString *> *want) {
    NSMutableSet *have = [NSMutableSet set];
    AZARows(db, [NSString stringWithFormat:@"PRAGMA table_info(%@)", table], ^(sqlite3_stmt *s) { const char *n = (const char *)sqlite3_column_text(s, 1); if (n) [have addObject:@(n)]; });
    for (NSString *w in want) if (![have containsObject:w]) return NO;
    return YES;
}
static AZACount *AZACountChats(NSArray<NSNumber *> *pks, BOOL group) {
    NSString *path = nil;
    for (NSURL *u in [AZABackup databases]) if ([u.lastPathComponent isEqual:@"ChatStorage.sqlite"]) path = u.path;
    sqlite3 *db = NULL;
    if (!path || !pks.count || sqlite3_open_v2(path.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) { AZALog(@"📊 estadísticas: no se pudo abrir"); sqlite3_close(db); return nil; }
    sqlite3_busy_timeout(db, 3000);
    AZACount *c = nil;
    if (AZAColumns(db, @"ZWAMESSAGE", @[@"ZCHATSESSION", @"ZISFROMME", @"ZMESSAGETYPE", @"ZMESSAGEDATE", @"ZGROUPMEMBER"])) {
        AZACount *r = c = [AZACount new];
        NSString *in = [NSString stringWithFormat:@"FROM ZWAMESSAGE WHERE ZCHATSESSION IN (%@) AND " REAL, [pks componentsJoinedByString:@","]];
        NSMutableDictionary *per = [NSMutableDictionary dictionary];
        AZARows(db, [NSString stringWithFormat:@"SELECT ZCHATSESSION, ZMESSAGETYPE, ZISFROMME, COUNT(*), MIN(ZMESSAGEDATE) %@ GROUP BY 1, 2, 3", in], ^(sqlite3_stmt *s) {
            long long n = sqlite3_column_int64(s, 3);
            NSNumber *k = @(sqlite3_column_int64(s, 0));
            double d = sqlite3_column_double(s, 4);
            r->total += n; r->types[AZATypeOf(sqlite3_column_int(s, 1))] += n;
            if (sqlite3_column_int(s, 2)) r->mine += n;
            per[k] = @([per[k] longLongValue] + n);
            if (!r.first || d < r.first) r.first = d;
        });
        r.perChat = per;
        AZARows(db, [NSString stringWithFormat:@"SELECT CAST(strftime('%%H', " LOCAL ") AS INTEGER), COUNT(*) %@ GROUP BY 1", in], ^(sqlite3_stmt *s) {
            int h = sqlite3_column_int(s, 0);
            if (h >= 0 && h < 24) r->hours[h] = sqlite3_column_int64(s, 1);
        });
        __block long long before = -10, run = 0;
        AZARows(db, [NSString stringWithFormat:@"SELECT CAST(julianday(date(" LOCAL ")) AS INTEGER), COUNT(*), MIN(ZMESSAGEDATE) %@ GROUP BY 1 ORDER BY 1", in], ^(sqlite3_stmt *s) {
            long long day = sqlite3_column_int64(s, 0), n = sqlite3_column_int64(s, 1);
            run = day == before + 1 ? run + 1 : 1;
            before = day; r.days++;
            if (run > r.streak) r.streak = run;
            if (n > r.bestCount) { r.bestCount = n; r.best = sqlite3_column_double(s, 2); }
        });
        if (group && AZAColumns(db, @"ZWAGROUPMEMBER", @[@"Z_PK", @"ZCONTACTNAME", @"ZMEMBERJID"])) {
            NSMutableArray *who = [NSMutableArray array];
            AZARows(db, [NSString stringWithFormat:@"SELECT m.ZCONTACTNAME, m.ZMEMBERJID, x.n FROM (SELECT ZGROUPMEMBER g, COUNT(*) n %@ AND ZISFROMME = 0 AND ZGROUPMEMBER IS NOT NULL GROUP BY 1) x "
                             "JOIN ZWAGROUPMEMBER m ON m.Z_PK = x.g ORDER BY x.n DESC LIMIT 8", in], ^(sqlite3_stmt *s) {
                const char *n = (const char *)sqlite3_column_text(s, 0), *j = (const char *)sqlite3_column_text(s, 1);
                NSString *jid = j ? @(j) : @"", *name = n ? @(n) : @"";
                if (!name.length) name = [jid hasSuffix:@"@s.whatsapp.net"] ? [@"+" stringByAppendingString:[jid componentsSeparatedByString:@"@"].firstObject] : T(@"Participante", @"Member");
                [who addObject:@[name, @(sqlite3_column_int64(s, 2))]];
            });
            r.people = who;
        }
    } else AZALog(@"📊 estadísticas: la base de datos cambió");
    sqlite3_close(db);
    return c;
}

#pragma mark - Gráfica de horas

@interface AZAHours : UIView
@property (nonatomic, copy) NSArray<NSNumber *> *values;       // 24
@end
@implementation AZAHours
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 104); }
- (void)setValues:(NSArray<NSNumber *> *)v {
    _values = [v copy];
    [self.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    for (NSUInteger i = 0; i < v.count; i++) { UIView *b = [UIView new]; b.layer.cornerRadius = 2.5; [self addSubview:b]; }
    for (int h = 0; h < 24; h += 6) {
        UILabel *l = AZAText([NSString stringWithFormat:@"%d", h], 11, UIFontWeightRegular, UIColor.secondaryLabelColor);
        l.tag = 100 + h; [self addSubview:l];
    }
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat step = self.bounds.size.width / 24, room = self.bounds.size.height - 18;
    double top = MAX(1, [[_values valueForKeyPath:@"@max.self"] doubleValue]);
    for (NSUInteger i = 0; i < _values.count; i++) {
        double v = _values[i].doubleValue;
        CGFloat h = v > 0 ? MAX(4, room * v / top) : 3;
        UIView *b = self.subviews[i];
        b.frame = CGRectMake(i * step + 1.5, room - h, step - 3, h);
        b.backgroundColor = v <= 0 ? [AZATheme separator] : v >= top ? [AZATheme accent] : [[AZATheme accent] colorWithAlphaComponent:0.45];
    }
    for (UIView *l in self.subviews) if (l.tag >= 100) { CGSize s = l.intrinsicContentSize; l.frame = CGRectMake((l.tag - 100) * step + 1.5, room + 4, s.width, s.height); }
}
@end

#pragma mark - Pantalla

@interface AZAStatsController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) AZAChat *chat;                   // nil = todos
@end
@implementation AZAStatsController {
    UITableView *_table;
    NSArray<AZAChat *> *_chats;                                // con sus números, de más a menos
    AZACount *_c;
    BOOL _done;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.chat ? self.chat.name : T(@"Estadísticas", @"Statistics");
    _table = AZACardTable(self, 20);
    NSArray<AZAChat *> *all = self.chat ? @[self.chat] : AZAChatList();
    BOOL group = self.chat.group;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *pks = [NSMutableArray array];
        for (AZAChat *c in all) if (c.pk > 0) [pks addObject:@(c.pk)];
        AZACount *c = AZACountChats(pks, group);
        NSArray *top = [[all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AZAChat *x, NSDictionary *b) { return [c.perChat[@(x.pk)] longLongValue] > 0; }]]
            sortedArrayUsingComparator:^NSComparisonResult(AZAChat *x, AZAChat *y) { return [c.perChat[@(y.pk)] ?: @0 compare:c.perChat[@(x.pk)] ?: @0]; }];
        dispatch_async(dispatch_get_main_queue(), ^{ self->_c = c; self->_chats = top; self->_done = YES; [self->_table reloadData]; });
    });
}
- (NSInteger)rows { return self.chat ? _c.people.count : MIN(30, _chats.count); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return !_c || !_c->total ? 1 : [self rows] ? 5 : 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 4 ? 1 + [self rows] : 1; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }

- (UIView *)legend:(NSString *)name value:(NSString *)v color:(UIColor *)c {
    UIView *dot = [UIView new];
    dot.backgroundColor = c; dot.layer.cornerRadius = 5;
    [NSLayoutConstraint activateConstraints:@[[dot.widthAnchor constraintEqualToConstant:10], [dot.heightAnchor constraintEqualToConstant:10]]];
    UILabel *n = AZAText(v, 15, UIFontWeightBold, UIColor.labelColor); AZAKeep(n);
    return AZAStack(UILayoutConstraintAxisHorizontal, 8, @[dot, AZAText(name, 14, UIFontWeightRegular, UIColor.labelColor), n]);
}
- (UITableViewCell *)totalCell {
    UIColor *dim = UIColor.secondaryLabelColor, *accent = [AZATheme accent], *other = AZAHex(0x2D9CFF);
    if (!_c || !_c->total) return AZACardTitle(!_done ? T(@"Contando…", @"Counting…") : _c ? T(@"Todavía no hay mensajes", @"No messages yet") : T(@"No se pudieron leer los mensajes", @"Couldn't read the messages"),
        _done && !_c ? T(@"Mándame el informe desde AZA › Registro.", @"Send the log from AZA › Diagnostics.") : nil);
    UILabel *n = AZAText(AZANum(_c->total), 26, UIFontWeightHeavy, UIColor.labelColor); AZAKeep(n);
    UIStackView *top = AZAStack(UILayoutConstraintAxisHorizontal, 10, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(T(@"Mensajes", @"Messages"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText([T(@"Desde el ", @"Since ") stringByAppendingString:AZADay(_c.first)], 13, UIFontWeightRegular, dim)]), n]);
    AZABar *bar = [AZABar new];
    long long theirs = _c->total - _c->mine;
    bar.full = _c->total;
    NSMutableArray *seg = [NSMutableArray array];
    if (_c->mine) [seg addObject:@[@(_c->mine), accent]];
    if (theirs) [seg addObject:@[@(theirs), other]];
    bar.parts = seg;
    UIStackView *all = AZAStack(UILayoutConstraintAxisVertical, 8, @[top, bar, [self legend:T(@"Enviados por ti", @"Sent by you") value:AZANum(_c->mine) color:accent],
        [self legend:self.chat && !self.chat.group ? [NSString stringWithFormat:T(@"De %@", @"From %@"), self.chat.name] : T(@"Recibidos", @"Received") value:AZANum(theirs) color:other]]);
    [all setCustomSpacing:14 afterView:top]; [all setCustomSpacing:12 afterView:bar];
    return AZACard(all, 16);
}
- (UITableViewCell *)daysCell {
    UIView *(^box)(NSString *, NSString *) = ^UIView *(NSString *v, NSString *n) {
        UILabel *a = AZAText(v, 20, UIFontWeightHeavy, [AZATheme accent]), *b = AZAText(n, 12, UIFontWeightRegular, UIColor.secondaryLabelColor);
        a.textAlignment = b.textAlignment = NSTextAlignmentCenter;
        a.numberOfLines = 1; a.adjustsFontSizeToFitWidth = YES; a.minimumScaleFactor = 0.6;
        return AZAStack(UILayoutConstraintAxisVertical, 2, @[a, b]);
    };
    UIStackView *row = AZAStack(UILayoutConstraintAxisHorizontal, 8, @[box(AZANum(llround((double)_c->total / MAX(1, _c.days))), T(@"por día", @"per day")),
        box(AZANum(_c.streak), T(@"días seguidos", @"days in a row")), box(AZANum(_c.bestCount), [T(@"el ", @"on ") stringByAppendingString:AZADay(_c.best)])]);
    row.distribution = UIStackViewDistributionFillEqually; row.alignment = UIStackViewAlignmentTop;
    return AZACard(row, 16);
}
- (UITableViewCell *)typesCell {
    NSArray *info = @[@[T(@"Textos", @"Texts"), @0xFFB454], @[T(@"Fotos", @"Photos"), @0x2D9CFF], @[T(@"Videos y GIF", @"Videos and GIFs"), @0xE23BE8], @[T(@"Audios", @"Audio"), @0x3DDC5B],
                      @[@"Stickers", @0x2FE3D0], @[T(@"Documentos", @"Documents"), @0xFF6B5E], @[T(@"Otros", @"Other"), @0x9A9AA0]];
    NSMutableArray *seg = [NSMutableArray array], *rows = [NSMutableArray arrayWithObject:AZAText(T(@"Qué se mandan", @"What you send"), 17, UIFontWeightBold, UIColor.labelColor)];
    AZABar *bar = [AZABar new];
    [rows addObject:bar];
    for (int i = 0; i < AZATypeCount; i++) {
        if (!_c->types[i]) continue;
        UIColor *c = AZAHex([info[i][1] unsignedIntValue]);
        if (_c->types[i] * 200 > _c->total) [seg addObject:@[@(_c->types[i]), c]];
        [rows addObject:[self legend:info[i][0] value:AZANum(_c->types[i]) color:c]];
    }
    bar.full = _c->total; bar.parts = seg;
    return AZACard(AZAStack(UILayoutConstraintAxisVertical, 10, rows), 16);
}
- (UITableViewCell *)hoursCell {
    NSMutableArray *v = [NSMutableArray array];
    int top = 0;
    for (int h = 0; h < 24; h++) { [v addObject:@(_c->hours[h])]; if (_c->hours[h] > _c->hours[top]) top = h; }
    AZAHours *g = [AZAHours new];
    g.values = v;
    return AZACard(AZAStack(UILayoutConstraintAxisVertical, 12, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(T(@"A qué hora escriben", @"When you write"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText([NSString stringWithFormat:T(@"Sobre todo entre las %d:00 y las %d:00.", @"Mostly between %d:00 and %d:00."), top, (top + 1) % 24], 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]), g]), 16);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) return [self totalCell];
    if (ip.section == 1) return [self daysCell];
    if (ip.section == 2) return [self typesCell];
    if (ip.section == 3) return [self hoursCell];
    if (!ip.row) return self.chat ? AZACardTitle(T(@"Quién escribe más", @"Who writes the most"), nil)
        : AZACardTitle(T(@"Chats con más mensajes", @"Busiest chats"), T(@"Toca uno para ver sus números. Los bloqueados no se cuentan.", @"Tap one to see its numbers. Locked chats are not counted."));
    NSString *name; long long n, most; UIView *face = nil;
    if (self.chat) { NSArray *p = _c.people[ip.row - 1]; name = p[0]; n = [p[1] longLongValue]; most = [_c.people[0][1] longLongValue]; }
    else { AZAChat *c = _chats[ip.row - 1]; name = c.name; n = [_c.perChat[@(c.pk)] longLongValue]; most = [_c.perChat[@(_chats[0].pk)] longLongValue]; face = AZAFaceView(c.face, c.group, 40); }
    UILabel *v = AZAText(AZANum(n), 15, UIFontWeightBold, UIColor.labelColor); AZAKeep(v);
    UILabel *l = AZAText(name, 16, UIFontWeightSemibold, UIColor.labelColor); l.numberOfLines = 1;
    AZABar *bar = [AZABar new];
    bar.backgroundColor = [AZATheme separator]; bar.full = MAX(1, most); bar.parts = @[@[@(n), [AZATheme accent]]];
    [bar.heightAnchor constraintEqualToConstant:5].active = YES;
    UIView *mid = AZAStack(UILayoutConstraintAxisVertical, 6, @[AZAStack(UILayoutConstraintAxisHorizontal, 8, @[l, v]), bar]);
    UITableViewCell *c = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, face ? @[face, mid, AZAArrow()] : @[mid]), 10);
    if (!self.chat) c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (self.chat || ip.section != 4 || !ip.row) return;
    AZAStatsController *v = [AZAStatsController new];
    v.chat = _chats[ip.row - 1];
    [self.navigationController pushViewController:v animated:YES];
}
@end
