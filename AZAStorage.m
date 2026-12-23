#import "AZAStorage.h"
#import "AZABackup.h"
#import "AZARestore.h"
#import "AZACallRec.h"
#import "AZAVault.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <fts.h>
#import <sys/stat.h>

// =====================================================================
// AZAWhats — Almacenamiento
// Solo se puede borrar lo que es de AZAWhats (estados y llamadas guardadas) y lo
// temporal. Los chats y sus fotos se ven, pero no se tocan desde aquí: WhatsApp
// lleva la cuenta de esos archivos y tiene su propia pantalla para borrarlos.
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
#define PREFS NSUserDefaults.standardUserDefaults
static NSString *AZASize(unsigned long long b) {
    if (b < 1000) return @"0 KB";
    return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile];
}
static NSString *AZADir(NSSearchPathDirectory d) { return NSSearchPathForDirectoriesInDomains(d, NSUserDomainMask, YES).firstObject; }

#pragma mark - Medir y limpiar (fuera del hilo principal)

// ¿Es un temporal que se puede borrar? Nada recién usado, ni bases de datos, ni lo que maneja iOS.
static BOOL AZACacheFile(const char *path, const struct stat *st, double age, BOOL busy) {
    if (time(NULL) - st->st_mtimespec.tv_sec < age) return NO;
    if (strstr(path, "/com.apple.") || (busy && strstr(path, "/aza-respaldo"))) return NO;
    const char *n = strrchr(path, '/'); n = n ? n + 1 : path;
    return !strstr(n, ".sqlite") && !strstr(n, ".db");
}
// Suma lo que ocupa una carpeta. Con cache=YES solo cuenta (o borra) lo temporal.
static unsigned long long AZAWalk(NSString *dir, BOOL cache, double age, BOOL erase) {
    if (!dir.length) return 0;
    BOOL busy = AZABackup.shared.running || AZARestore.busy;
    char *paths[] = { strdup(dir.fileSystemRepresentation), NULL };
    unsigned long long sum = 0;
    FTS *f = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    for (FTSENT *e; f && (e = fts_read(f)); ) {
        if (e->fts_info != FTS_F) continue;
        if (cache && !AZACacheFile(e->fts_path, e->fts_statp, age, busy)) continue;
        if (erase && unlink(e->fts_path)) continue;
        sum += (unsigned long long)e->fts_statp->st_blocks * 512;
    }
    if (f) fts_close(f);
    free(paths[0]);
    return sum;
}
static const double kFresh = 600;                 // lo de los últimos 10 minutos puede estar en uso
static unsigned long long AZACache(double age, BOOL erase) {
    return AZAWalk(NSTemporaryDirectory(), YES, age, erase) + AZAWalk(AZADir(NSCachesDirectory), YES, age, erase);
}

static NSInteger AZAEvery(void) {                 // 0 = nunca, 1 = diaria, 7 = semanal
    NSNumber *n = [PREFS objectForKey:@"aza_clean_every"];
    if ([n isKindOfClass:NSNumber.class] && !n.integerValue == ![PREFS boolForKey:@"auto_clean"]) return n.integerValue;
    return [PREFS boolForKey:@"auto_clean"] ? 1 : 0;
}
void AZAStorageAutoClean(void) {
    NSInteger every = AZAEvery(), max = [PREFS integerForKey:@"aza_clean_max"];
    NSDate *last = [PREFS objectForKey:@"aza_last_clean"];
    if (![last isKindOfClass:NSDate.class]) last = NSDate.distantPast;
    if (every && fabs(last.timeIntervalSinceNow) >= every * 86400) {
        [PREFS setObject:NSDate.date forKey:@"aza_last_clean"];
        AZALog(@"🧹 limpieza automática: %@", AZASize(AZACache(3 * 86400, YES)));
    }
    if (max > 0) {
        unsigned long long now = AZACache(kFresh, NO);
        if (now > (unsigned long long)max * 1000000) AZALog(@"🧹 la caché pasó de %ld MB: se liberó %@", (long)max, AZASize(AZACache(kFresh, YES)));
    }
}

#pragma mark - Piezas de la pantalla

static UIColor *AZAHex(uint32_t c) { return [UIColor colorWithRed:(c >> 16) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1]; }
static UILabel *AZAText(NSString *s, CGFloat size, UIFontWeight w, UIColor *c) {
    UILabel *l = [UILabel new];
    l.text = s; l.font = [UIFont systemFontOfSize:size weight:w]; l.textColor = c; l.numberOfLines = 0;
    return l;
}
static UIStackView *AZAStack(UILayoutConstraintAxis axis, CGFloat gap, NSArray *views) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = axis; s.spacing = gap;
    if (axis == UILayoutConstraintAxisHorizontal) s.alignment = UIStackViewAlignmentCenter;
    return s;
}
static void AZAKeep(UIView *v) {                  // que no se encoja ni se estire a lo ancho
    [v setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
}

// Barra de trozos de colores: parts = @[@[valor, color], …]; full = cuánto es la barra entera
@interface AZABar : UIView
@property (nonatomic, copy) NSArray<NSArray *> *parts;
@property (nonatomic) double full;
@end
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

typedef NS_ENUM(NSInteger, AZAKind) { AZAKindMedia, AZAKindChats, AZAKindCalls, AZAKindStatus, AZAKindBefore, AZAKindCache };
@interface AZAPart : NSObject
@property (nonatomic) AZAKind kind;
@property (nonatomic, copy) NSString *title, *info, *icon, *badge;
@property (nonatomic, strong) UIColor *color, *badgeColor;
@property (nonatomic) unsigned long long bytes;
@property (nonatomic) BOOL locked, opens;
@end
@implementation AZAPart
@end

#pragma mark - Pantalla

@interface AZAStorageController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation AZAStorageController {
    UITableView *_table;
    UIButton *_clean;
    NSArray<AZAPart *> *_parts;                   // de mayor a menor; los que no se borran, al final
    NSArray<NSArray *> *_places;                  // @[nombre, bytes]
    unsigned long long _total;
    NSMutableSet<NSNumber *> *_picked;
    BOOL _loading;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Almacenamiento", @"Storage");
    _picked = [NSMutableSet set];
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self; _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension; _table.estimatedRowHeight = 70;
    [AZATheme styleTable:_table];
    _table.contentInset = UIEdgeInsetsMake(0, 0, 76, 0);
    [self.view addSubview:_table];

    _clean = [UIButton buttonWithType:UIButtonTypeSystem];
    _clean.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _clean.layer.cornerRadius = 25;
    _clean.translatesAutoresizingMaskIntoConstraints = NO;
    [_clean addTarget:self action:@selector(cleanPicked) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_clean];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_clean.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20], [_clean.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
        [_clean.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12], [_clean.heightAnchor constraintEqualToConstant:50],
    ]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                                                              style:UIBarButtonItemStylePlain target:self action:@selector(measure)];
    [self refresh];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self measure]; }

- (AZAPart *)part:(AZAKind)k title:(NSString *)t info:(NSString *)i icon:(NSString *)n color:(uint32_t)c badge:(NSString *)b badgeColor:(uint32_t)bc bytes:(unsigned long long)s {
    AZAPart *p = [AZAPart new];
    p.kind = k; p.title = t; p.info = i; p.icon = n; p.color = AZAHex(c); p.badge = b; p.badgeColor = AZAHex(bc); p.bytes = s;
    p.locked = b == nil; p.opens = k == AZAKindCalls || k == AZAKindStatus;
    return p;
}
- (void)measure {
    if (_loading) return;
    _loading = YES;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    id m = [AZABackup manager];
    NSURL *box = [m respondsToSelector:NSSelectorFromString(@"containerURL")] ? [m valueForKey:@"containerURL"] : nil;
    NSString *group = [box isKindOfClass:NSURL.class] ? box.path : nil, *media = [AZABackup mediaRoots][@"Mensajes"].path;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long docs = AZAWalk(AZADir(NSDocumentDirectory), NO, 0, NO), lib = AZAWalk(AZADir(NSLibraryDirectory), NO, 0, NO),
            tmp = AZAWalk(NSTemporaryDirectory(), NO, 0, NO), shared = AZAWalk(group, NO, 0, NO);
        unsigned long long photos = AZAWalk(media, NO, 0, NO), calls = AZAWalk([AZAVault folder:@"Llamadas"], NO, 0, NO), status = AZAWalk([AZAVault folder:@"Estados"], NO, 0, NO),
            before = AZAWalk([group stringByAppendingPathComponent:@"aza-previo"], NO, 0, NO), cache = AZACache(kFresh, NO);
        unsigned long long total = docs + lib + tmp + shared, known = photos + calls + status + before + cache;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *important = T(@"Importante", @"Important"), *safe = T(@"Seguro", @"Safe");
            NSMutableArray *a = [NSMutableArray array];
            [a addObject:[self part:AZAKindCache title:T(@"Caché y temporales", @"Cache and temporary") info:T(@"Archivos de paso. WhatsApp los vuelve a crear si los necesita.", @"Leftover files. WhatsApp recreates them if needed.")
                               icon:@"wind" color:0x3DDC5B badge:safe badgeColor:0x3DDC5B bytes:cache]];
            [a addObject:[self part:AZAKindStatus title:T(@"Estados guardados", @"Saved status") info:T(@"Las fotos y videos que descargaste. Ábrelos para elegir.", @"Photos and videos you downloaded. Open to pick.")
                               icon:@"photo.on.rectangle.angled" color:0x2FE3D0 badge:important badgeColor:0xFF9F2E bytes:status]];
            [a addObject:[self part:AZAKindCalls title:T(@"Llamadas grabadas", @"Recorded calls") info:T(@"Tus grabaciones. Ábrelas para elegir.", @"Your recordings. Open to pick.")
                               icon:@"recordingtape" color:0xE23BE8 badge:important badgeColor:0xFF9F2E bytes:calls]];
            if (before) [a addObject:[self part:AZAKindBefore title:T(@"Chats de antes de restaurar", @"Chats from before restoring") info:T(@"Sirven para deshacer la restauración. Se borran solos a los 7 días.", @"Used to undo the restore. Deleted by themselves after 7 days.")
                               icon:@"arrow.uturn.backward" color:0xFFD24A badge:important badgeColor:0xFF9F2E bytes:before]];
            [a sortUsingComparator:^NSComparisonResult(AZAPart *x, AZAPart *y) { return x.bytes < y.bytes ? NSOrderedDescending : x.bytes > y.bytes ? NSOrderedAscending : NSOrderedSame; }];
            [a addObject:[self part:AZAKindMedia title:T(@"Fotos, videos y audios", @"Photos, videos and audio") info:T(@"De tus chats. Se borran en Ajustes de WhatsApp › Almacenamiento y datos.", @"From your chats. Delete them in WhatsApp Settings › Storage and data.")
                               icon:@"lock.fill" color:0x2D9CFF badge:nil badgeColor:0 bytes:photos]];
            [a addObject:[self part:AZAKindChats title:T(@"Chats y datos", @"Chats and data") info:T(@"Protegidos: WhatsApp los necesita.", @"Protected: WhatsApp needs them.")
                               icon:@"lock.fill" color:0xFFB454 badge:nil badgeColor:0 bytes:total > known ? total - known : 0]];
            self->_parts = a;
            self->_total = total;
            self->_places = @[@[@"AppGroup", @(shared)], @[@"Documents", @(docs)], @[@"Library", @(lib)], @[@"tmp", @(tmp)]];
            self->_loading = NO;
            self.navigationItem.rightBarButtonItem.enabled = YES;
            [self refresh];
        });
    });
}
- (unsigned long long)pickedBytes {
    unsigned long long s = 0;
    for (AZAPart *p in _parts) if ([_picked containsObject:@(p.kind)]) s += p.bytes;
    return s;
}
- (void)refresh {
    [_table reloadData];
    unsigned long long s = [self pickedBytes];
    BOOL on = _picked.count && s > 0;
    [_clean setTitle:[NSString stringWithFormat:T(@"Limpiar seleccionado  %@", @"Clean selected  %@"), AZASize(s)] forState:UIControlStateNormal];
    _clean.enabled = on;
    _clean.backgroundColor = on ? UIColor.systemRedColor : [AZATheme separator];
    [_clean setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [_clean setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateDisabled];
}

#pragma mark Borrar

- (void)ask:(NSString *)title info:(NSString *)info then:(void (^)(void))go {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:info preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Borrar", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { go(); }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)cleanPicked {
    NSMutableArray *lost = [NSMutableArray array];
    for (AZAPart *p in _parts) if ([_picked containsObject:@(p.kind)] && p.kind != AZAKindCache) [lost addObject:p.title];
    NSString *info = lost.count ? [NSString stringWithFormat:T(@"Se borra para siempre: %@.", @"Deleted forever: %@."), [lost componentsJoinedByString:@", "]]
                                : T(@"No toca tus chats ni lo que guardaste.", @"Your chats and saved files are not touched.");
    [self ask:[NSString stringWithFormat:T(@"¿Liberar %@?", @"Free up %@?"), AZASize([self pickedBytes])] info:info then:^{ [self erase:[self->_picked copy]]; }];
}
- (void)erase:(NSSet<NSNumber *> *)kinds {
    id m = [AZABackup manager];
    NSURL *box = [m respondsToSelector:NSSelectorFromString(@"containerURL")] ? [m valueForKey:@"containerURL"] : nil;
    NSString *before = [box isKindOfClass:NSURL.class] ? [box.path stringByAppendingPathComponent:@"aza-previo"] : nil;
    [_picked removeAllObjects];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long freed = 0;
        for (NSNumber *k in kinds) {
            if (k.integerValue == AZAKindCache) freed += AZACache(kFresh, YES);
            else if (k.integerValue == AZAKindCalls || k.integerValue == AZAKindStatus) {
                NSString *dir = [AZAVault folder:k.integerValue == AZAKindCalls ? @"Llamadas" : @"Estados"];
                for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
                    if ([f hasPrefix:@"."]) continue;              // la llamada que se está grabando
                    NSString *p = [dir stringByAppendingPathComponent:f];
                    unsigned long long s = [[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil] fileSize];
                    if ([NSFileManager.defaultManager removeItemAtPath:p error:nil]) freed += s;
                }
            } else if (k.integerValue == AZAKindBefore && before && !AZARestore.busy) {
                unsigned long long s = AZAWalk(before, NO, 0, NO);
                if ([NSFileManager.defaultManager removeItemAtPath:before error:nil]) freed += s;
            }
        }
        AZALog(@"🧹 almacenamiento: se liberó %@", AZASize(freed));
        dispatch_async(dispatch_get_main_queue(), ^{
            [self measure];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:T(@"Se liberó %@", @"Freed %@"), AZASize(freed)] message:nil preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        });
    });
}
- (void)pick:(UIButton *)b { [self flip:_parts[b.tag]]; }
- (void)flip:(AZAPart *)p {
    if (p.locked || !p.bytes) return;
    if ([_picked containsObject:@(p.kind)]) [_picked removeObject:@(p.kind)]; else [_picked addObject:@(p.kind)];
    [self refresh];
}

#pragma mark Tabla

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s < 2 ? 1 : s == 2 ? 1 + _parts.count : 3; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }

- (UITableViewCell *)cell:(UIView *)content pad:(CGFloat)pad {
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
- (UIView *)symbol:(NSString *)name color:(UIColor *)color {
    UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]];
    i.tintColor = color; i.contentMode = UIViewContentModeCenter;
    [i.widthAnchor constraintEqualToConstant:26].active = YES;
    return i;
}
- (UITableViewCell *)usageCell {
    UIColor *dim = UIColor.secondaryLabelColor;
    UILabel *total = AZAText(_parts ? AZASize(_total) : @"…", 26, UIFontWeightHeavy, UIColor.labelColor);
    AZAKeep(total);
    UIStackView *top = AZAStack(UILayoutConstraintAxisHorizontal, 10, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[
        AZAText(T(@"Uso de WhatsApp", @"WhatsApp usage"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText(_parts ? T(@"Chats, archivos y datos temporales.", @"Chats, files and temporary data.") : T(@"Calculando…", @"Calculating…"), 13, UIFontWeightRegular, dim)]), total]);
    AZABar *bar = [AZABar new];
    bar.full = MAX(1.0, (double)_total);
    NSMutableArray *seg = [NSMutableArray array];
    for (AZAPart *p in _parts) if (p.bytes * 500 > _total) [seg addObject:@[@(p.bytes), p.color]];     // menos del 0.2 % no se dibuja
    bar.parts = seg;
    UIStackView *all = AZAStack(UILayoutConstraintAxisVertical, 4, @[top, bar,
        AZAText(T(@"Seleccionado para liberar", @"Selected to free up"), 13, UIFontWeightRegular, dim),
        AZAText(AZASize([self pickedBytes]), 21, UIFontWeightHeavy, [AZATheme accent])]);
    [all setCustomSpacing:14 afterView:top]; [all setCustomSpacing:12 afterView:bar];
    return [self cell:all pad:16];
}
- (UITableViewCell *)placesCell {
    NSMutableArray *rows = [NSMutableArray arrayWithObject:AZAText(T(@"Desglose por ubicación", @"By location"), 17, UIFontWeightBold, UIColor.labelColor)];
    double top = 1;
    for (NSArray *p in _places) top = MAX(top, [p[1] doubleValue]);
    for (NSArray *p in _places) {
        UIFont *mono = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
        UILabel *n = AZAText(p[0], 14, UIFontWeightRegular, UIColor.labelColor), *s = AZAText(AZASize([p[1] unsignedLongLongValue]), 14, UIFontWeightRegular, UIColor.secondaryLabelColor);
        n.font = s.font = mono; AZAKeep(s);
        AZABar *b = [AZABar new];
        b.backgroundColor = [AZATheme separator];
        b.full = top; b.parts = @[@[p[1], [AZATheme accent]]];
        [b.heightAnchor constraintEqualToConstant:6].active = YES;
        [rows addObject:AZAStack(UILayoutConstraintAxisVertical, 6, @[AZAStack(UILayoutConstraintAxisHorizontal, 8, @[n, s]), b])];
    }
    if (!_places) [rows addObject:AZAText(T(@"Calculando…", @"Calculating…"), 13, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    return [self cell:AZAStack(UILayoutConstraintAxisVertical, 12, rows) pad:16];
}
- (UITableViewCell *)partCell:(NSInteger)i {
    AZAPart *p = _parts[i];
    UIColor *dim = UIColor.secondaryLabelColor;
    UILabel *title = AZAText(p.title, 16, UIFontWeightSemibold, UIColor.labelColor);
    UIView *head = title;
    if (p.badge) {
        UILabel *b = AZAText([NSString stringWithFormat:@"  %@  ", p.badge], 11, UIFontWeightBold, p.badgeColor);
        b.backgroundColor = [p.badgeColor colorWithAlphaComponent:0.18];
        b.layer.cornerRadius = 9; b.clipsToBounds = YES;
        [b.heightAnchor constraintEqualToConstant:18].active = YES;
        AZAKeep(b);
        UIView *fill = [UIView new];
        [fill setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
        head = AZAStack(UILayoutConstraintAxisHorizontal, 6, @[title, b, fill]);
    }
    UILabel *info = AZAText(p.info, 12, UIFontWeightRegular, dim);
    double pct = _total ? 100.0 * p.bytes / _total : 0;
    UILabel *size = AZAText(AZASize(p.bytes), 15, UIFontWeightBold, UIColor.labelColor), *part = AZAText([NSString stringWithFormat:@"%.1f%%", pct], 12, UIFontWeightRegular, dim);
    size.textAlignment = part.textAlignment = NSTextAlignmentRight;
    AZAKeep(size); AZAKeep(part);
    NSMutableArray *row = [NSMutableArray array];
    if (!p.locked) {
        BOOL on = [_picked containsObject:@(p.kind)];
        UIButton *k = [UIButton buttonWithType:UIButtonTypeSystem];
        k.tag = i; k.enabled = p.bytes > 0;
        k.accessibilityLabel = p.title;
        [k setImage:[UIImage systemImageNamed:on ? @"checkmark.circle.fill" : @"circle" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightRegular]] forState:UIControlStateNormal];
        k.tintColor = on ? [AZATheme accent] : UIColor.tertiaryLabelColor;
        [k addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
        [k.widthAnchor constraintEqualToConstant:30].active = YES;
        [k.heightAnchor constraintEqualToConstant:44].active = YES;
        [row addObject:k];
    }
    [row addObjectsFromArray:@[[self symbol:p.icon color:p.color], AZAStack(UILayoutConstraintAxisVertical, 3, @[head, info]), AZAStack(UILayoutConstraintAxisVertical, 2, @[size, part])]];
    if (p.opens) {
        UIImageView *a = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]]];
        a.tintColor = [AZATheme chevron]; AZAKeep(a);
        [row addObject:a];
    }
    return [self cell:AZAStack(UILayoutConstraintAxisHorizontal, 10, row) pad:10];
}
// Fila con un menú a la derecha: options = @[@[valor, nombre], …]
- (UITableViewCell *)menuCell:(NSString *)icon title:(NSString *)title info:(NSString *)info options:(NSArray<NSArray *> *)options now:(NSInteger)now set:(void (^)(NSInteger))set {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    NSMutableArray *acts = [NSMutableArray array];
    __weak AZAStorageController *me = self;
    for (NSArray *o in options) {
        NSInteger v = [o[0] integerValue];
        UIAction *a = [UIAction actionWithTitle:o[1] image:nil identifier:nil handler:^(UIAction *x) { set(v); [me refresh]; }];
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
    UIStackView *text = AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(title, 16, UIFontWeightSemibold, UIColor.labelColor), AZAText(info, 12, UIFontWeightRegular, UIColor.secondaryLabelColor)]);
    return [self cell:AZAStack(UILayoutConstraintAxisHorizontal, 10, @[[self symbol:icon color:UIColor.labelColor], text, b]) pad:12];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) return [self usageCell];
    if (ip.section == 1) return [self placesCell];
    if (ip.section == 2) {
        if (ip.row) return [self partCell:ip.row - 1];
        return [self cell:AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(T(@"Elementos para limpiar", @"Things to clean"), 17, UIFontWeightBold, UIColor.labelColor),
            AZAText(T(@"Marca el círculo de lo que quieras borrar.", @"Tap the circle of what you want to delete."), 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]) pad:14];
    }
    if (ip.row == 0) {
        unsigned long long cache = 0;
        for (AZAPart *p in _parts) if (p.kind == AZAKindCache) cache = p.bytes;
        UILabel *s = AZAText(AZASize(cache), 15, UIFontWeightRegular, UIColor.secondaryLabelColor); AZAKeep(s);
        UITableViewCell *c = [self cell:AZAStack(UILayoutConstraintAxisHorizontal, 10, @[[self symbol:@"trash" color:UIColor.systemRedColor],
            AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(T(@"Limpiar caché", @"Clear cache"), 16, UIFontWeightSemibold, UIColor.systemRedColor),
                AZAText(T(@"No toca tus chats, estados ni llamadas.", @"Your chats, statuses and calls are not touched."), 12, UIFontWeightRegular, UIColor.secondaryLabelColor)]), s]) pad:12];
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    if (ip.row == 1)
        return [self menuCell:@"clock.arrow.circlepath" title:T(@"Limpieza automática", @"Automatic cleaning") info:T(@"Borra lo temporal de más de 3 días al abrir WhatsApp", @"Deletes temporary files older than 3 days when WhatsApp opens")
            options:@[@[@0, T(@"Desactivada", @"Off")], @[@1, T(@"Diaria", @"Daily")], @[@7, T(@"Semanal", @"Weekly")]] now:AZAEvery() set:^(NSInteger v) {
                [PREFS setInteger:v forKey:@"aza_clean_every"]; [PREFS setBool:v > 0 forKey:@"auto_clean"]; }];
    return [self menuCell:@"gauge" title:T(@"Borrar si supera", @"Clean when over") info:T(@"Se revisa al abrir WhatsApp", @"Checked when WhatsApp opens")
        options:@[@[@0, T(@"Desactivado", @"Off")], @[@250, @"250 MB"], @[@500, @"500 MB"], @[@1000, @"1 GB"]] now:[PREFS integerForKey:@"aza_clean_max"] set:^(NSInteger v) {
            [PREFS setInteger:v forKey:@"aza_clean_max"]; }];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 3 && ip.row == 0) {
        [self ask:T(@"¿Limpiar la caché?", @"Clear the cache?") info:T(@"No toca tus chats ni lo que guardaste.", @"Your chats and saved files are not touched.") then:^{ [self erase:[NSSet setWithObject:@(AZAKindCache)]]; }];
        return;
    }
    if (ip.section != 2 || !ip.row) return;
    AZAPart *p = _parts[ip.row - 1];
    if (p.kind == AZAKindCalls) [self.navigationController pushViewController:[AZACallsController new] animated:YES];
    else if (p.kind == AZAKindStatus) [self.navigationController pushViewController:[AZAStatusVaultController new] animated:YES];
    else [self flip:p];
}
@end
