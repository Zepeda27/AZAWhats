#import "AZABackup.h"
#import "AZACloud.h"
#import "AZANotes.h"
#import "AZATheme.h"
#import "AZALog.h"
#import "AZAVersion.h"
#import <CommonCrypto/CommonCrypto.h>
#import <Network/Network.h>
#import <objc/runtime.h>
#import <sqlite3.h>

// =====================================================================
// AZAWhats — Respaldo en la nube
//  · Chats: copia de las bases de datos en un .zip; se guardan las 3 últimas.
//  · Multimedia: en partes de ~100 MB y solo lo nuevo, para no subir todo cada vez.
//  · Nunca se incluyen las llaves de cifrado de la cuenta (Axolotl): no hacen
//    falta para recuperar chats, y quien las tuviera podría hacerse pasar por uno.
//  · iOS no deja trabajar con WhatsApp cerrado: se hace al abrirlo cuando ya toca.
// (rutas revisadas en WhatsApp 26.49.75: WALocalStorageURLManager)
// =====================================================================

NSString *const kAZABackupChanged = @"AZABackupChanged";
static const unsigned long long kPart = 100ull << 20;
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
#define PREFS [NSUserDefaults standardUserDefaults]

@interface NSObject (AZAPaths)
- (NSURL *)containerURL;
- (NSURL *)userContainerURL;
- (NSURL *)messageDirectoryURLInAppGroup;
@end

// WhatsApp crea uno de estos al abrirse: guardamos los que haya para saber dónde están los chats
static NSMutableArray *gManagers;
static id (*gInit)(id, SEL, id);
static id AZAInit(id self, SEL _cmd, id url) {
    id x = gInit(self, _cmd, url);
    if (x) @synchronized (gManagers) { if (gManagers.count < 8) [gManagers addObject:x]; }
    return x;
}
__attribute__((constructor)) static void AZABackupHook(void) {
    gManagers = [NSMutableArray array];
    Method m = class_getInstanceMethod(objc_getClass("WALocalStorageURLManager"), NSSelectorFromString(@"initWithContainerURL:"));
    if (m) { gInit = (id (*)(id, SEL, id))method_getImplementation(m); method_setImplementation(m, (IMP)AZAInit); }
    (void)[AZABackup shared];
}

@implementation AZABackup { volatile BOOL _stop; UIBackgroundTaskIdentifier _bg; nw_path_monitor_t _net; BOOL _online, _wifi; NSDate *_tried; }

+ (instancetype)shared { static AZABackup *x; static dispatch_once_t o; dispatch_once(&o, ^{ x = [self new]; }); return x; }
- (instancetype)init {
    if ((self = [super init])) {
        _bg = UIBackgroundTaskInvalid;
        [PREFS registerDefaults:@{ @"aza_bk_wifi": @YES, @"aza_bk_media": @YES }];
        _net = nw_path_monitor_create();
        nw_path_monitor_set_queue(_net, dispatch_get_main_queue());
        __weak AZABackup *me = self;
        nw_path_monitor_set_update_handler(_net, ^(nw_path_t p) {
            AZABackup *s = me; if (!s) return;
            s->_online = nw_path_get_status(p) == nw_path_status_satisfied;
            s->_wifi = s->_online && !nw_path_is_expensive(p);
        });
        nw_path_monitor_start(_net);
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [me checkSchedule]; });
        }];
    }
    return self;
}

#pragma mark Ajustes

- (NSInteger)every { return [PREFS integerForKey:@"aza_bk_every"]; }
- (void)setEvery:(NSInteger)v { [PREFS setInteger:v forKey:@"aza_bk_every"]; [self checkSchedule]; }
- (BOOL)wifiOnly { return [PREFS boolForKey:@"aza_bk_wifi"]; }
- (void)setWifiOnly:(BOOL)v { [PREFS setBool:v forKey:@"aza_bk_wifi"]; }
- (BOOL)media { return [PREFS boolForKey:@"aza_bk_media"]; }
- (void)setMedia:(BOOL)v { [PREFS setBool:v forKey:@"aza_bk_media"]; }
- (NSDate *)last { return [PREFS objectForKey:@"aza_bk_last"]; }
+ (NSArray<id<AZACloud>> *)clouds { return @[AZADropbox.shared]; }
+ (id<AZACloud>)linked { for (id<AZACloud> c in [self clouds]) if (c.available && c.account) return c; return nil; }

- (void)say:(NSString *)s {
    dispatch_async(dispatch_get_main_queue(), ^{ self->_status = s; [[NSNotificationCenter defaultCenter] postNotificationName:kAZABackupChanged object:nil]; });
}

- (void)checkSchedule {
    if (_running || !self.every || ![AZABackup linked] || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (!_online || (self.wifiOnly && !_wifi)) return;
    if (_tried && -_tried.timeIntervalSinceNow < 1800) return;           // si falló, no insistir enseguida
    NSDate *due = self.last ? [NSCalendar.currentCalendar dateByAddingUnit:self.every == 30 ? NSCalendarUnitMonth : NSCalendarUnitDay
                                 value:self.every == 30 ? 1 : self.every toDate:self.last options:0] : nil;
    if (due.timeIntervalSinceNow > 0) return;
    [self start:NO];
}

#pragma mark Juntar

+ (id)manager {
    @synchronized (gManagers) {
        for (id m in gManagers.reverseObjectEnumerator)
            if ([self find:@"ChatStorage.sqlite" in:m]) return m;
    }
    return nil;
}
+ (NSURL *)find:(NSString *)file in:(id)m {
    for (NSString *s in @[@"userContainerURL", @"containerURL"]) {
        NSURL *d = [m respondsToSelector:NSSelectorFromString(s)] ? [m valueForKey:s] : nil;
        NSURL *u = [d isKindOfClass:NSURL.class] ? [d URLByAppendingPathComponent:file] : nil;
        if (u && [NSFileManager.defaultManager fileExistsAtPath:u.path]) return u;
    }
    return nil;
}
// Copia coherente aunque WhatsApp esté escribiendo en ese momento
+ (BOOL)copyDB:(NSURL *)from to:(NSURL *)to {
    sqlite3 *a = NULL, *b = NULL; int rc = SQLITE_ERROR;
    if (sqlite3_open_v2(from.fileSystemRepresentation, &a, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK
        && sqlite3_open_v2(to.fileSystemRepresentation, &b, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) == SQLITE_OK) {
        sqlite3_busy_timeout(a, 10000);
        sqlite3_backup *k = sqlite3_backup_init(b, "main", a, "main");
        for (int i = 0; k && i < 20; i++) {
            rc = sqlite3_backup_step(k, -1);
            if (rc != SQLITE_BUSY && rc != SQLITE_LOCKED) break;
            sqlite3_sleep(250);
        }
        if (k) sqlite3_backup_finish(k);
    }
    sqlite3_close(a); sqlite3_close(b);
    return rc == SQLITE_DONE;
}
+ (NSURL *)freshFolder:(NSString *)name {
    NSURL *d = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"aza-respaldo/" stringByAppendingString:name] isDirectory:YES];
    [NSFileManager.defaultManager removeItemAtURL:d error:nil];
    return [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil] ? d : nil;
}
// iOS hace el .zip de una carpeta
+ (NSURL *)zip:(NSURL *)dir error:(NSError **)e {
    NSURL *out = [dir.URLByDeletingLastPathComponent URLByAppendingPathComponent:[dir.lastPathComponent stringByAppendingString:@".zip"]];
    [NSFileManager.defaultManager removeItemAtURL:out error:nil];
    __block BOOL ok = NO; __block NSError *me = nil; NSError *ce = nil;
    [[NSFileCoordinator new] coordinateReadingItemAtURL:dir options:NSFileCoordinatorReadingForUploading error:&ce
        byAccessor:^(NSURL *z) { NSError *x = nil; ok = [NSFileManager.defaultManager moveItemAtURL:z toURL:out error:&x]
                                                     || [NSFileManager.defaultManager copyItemAtURL:z toURL:out error:&x]; me = x; }];
    if (!ok && e) *e = ce ?: me;
    return ok ? out : nil;
}
+ (NSString *)stamp {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HH.mm";
    return [f stringFromDate:NSDate.date];
}

- (NSURL *)makeChats:(NSError **)e {
    id m = [AZABackup manager];
    NSURL *chats = m ? [AZABackup find:@"ChatStorage.sqlite" in:m] : nil;
    if (!chats) { if (e) *e = AZAErr(@"No encontré los chats de WhatsApp.", @"Couldn't find the WhatsApp chats."); return nil; }
    unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:chats.path error:nil].fileSize;
    long long space = [[NSFileManager.defaultManager attributesOfFileSystemForPath:NSHomeDirectory() error:nil][NSFileSystemFreeSize] longLongValue];
    if (space < (long long)(size * 2 + kPart)) { if (e) *e = AZAErr(@"No hay espacio en el iPhone para preparar el respaldo.", @"Not enough space on the iPhone to prepare the backup."); return nil; }
    NSURL *dir = [AZABackup freshFolder:[@"Chats " stringByAppendingString:[AZABackup stamp]]];
    if (!dir) { if (e) *e = AZAErr(@"No pude preparar el respaldo.", @"Couldn't prepare the backup."); return nil; }

    NSMutableArray *got = [NSMutableArray array];
    for (NSString *n in @[@"ChatStorage", @"ContactsV2", @"LID", @"Labels", @"CallHistory", @"Sticker",
                          @"BackedUpKeyValue", @"BackedUpStorageDatabase", @"ExtChatDatabase"]) {
        NSString *file = [n stringByAppendingString:@".sqlite"];
        NSURL *u = [AZABackup find:file in:m];
        if (u && [AZABackup copyDB:u to:[dir URLByAppendingPathComponent:file]]) [got addObject:n];
        else [NSFileManager.defaultManager removeItemAtURL:[dir URLByAppendingPathComponent:file] error:nil];
    }
    if (![got containsObject:@"ChatStorage"]) {
        [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
        if (e) *e = AZAErr(@"No pude copiar los chats.", @"Couldn't copy the chats."); return nil;
    }
    NSDictionary *info = @{ @"app": @"AZAWhats", @"version": AZA_VERSION, @"formato": @1, @"fecha": [AZABackup stamp], @"bases": got,
        @"whatsapp": NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"", @"respuestas": [AZAQuick all] };
    [[NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingPrettyPrinted error:nil] writeToURL:[dir URLByAppendingPathComponent:@"info.json"] atomically:YES];
    NSURL *z = [AZABackup zip:dir error:e];
    [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
    AZALog(@"☁️ respaldo: %@", [got componentsJoinedByString:@", "]);
    return z;
}

#pragma mark Multimedia: qué ya se subió (8 bytes por archivo)

- (NSURL *)doneFile:(id<AZACloud>)c {
    NSURL *d = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    [NSFileManager.defaultManager createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil];
    return [d URLByAppendingPathComponent:[NSString stringWithFormat:@"aza-subido-%@.bin", c.name]];
}
static NSNumber *AZAMark(NSString *path, unsigned long long size) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; uint64_t v;
    NSData *d = [[NSString stringWithFormat:@"%@|%llu", path, size] dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h); memcpy(&v, h, 8);
    return @(v);
}

- (BOOL)sendMedia:(id<AZACloud>)c error:(NSError **)e {
    NSURL *root = [[AZABackup manager] messageDirectoryURLInAppGroup];
    NSURL *store = [self doneFile:c];
    NSMutableData *raw = [NSMutableData dataWithContentsOfURL:store] ?: [NSMutableData data];
    NSMutableSet *done = [NSMutableSet set];
    const uint64_t *p = raw.bytes; for (NSUInteger i = 0; i < raw.length / 8; i++) [done addObject:@(p[i])];

    NSArray *keys = @[NSURLFileSizeKey, NSURLIsRegularFileKey];
    NSMutableArray<NSArray *> *todo = [NSMutableArray array]; unsigned long long total = 0, sent = 0;
    NSString *base = [root.path stringByAppendingString:@"/"];
    for (NSURL *u in [NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:keys
                          options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]) {
        NSDictionary *v = [u resourceValuesForKeys:keys error:nil];
        if (![v[NSURLIsRegularFileKey] boolValue] || ![u.path hasPrefix:base]) continue;
        NSString *rel = [u.path substringFromIndex:base.length];
        if ([rel hasPrefix:@"tmp"] || [rel hasSuffix:@".tmp"] || [rel hasSuffix:@".enc"]) continue;
        unsigned long long s = [v[NSURLFileSizeKey] unsignedLongLongValue]; NSNumber *k = AZAMark(rel, s);
        if (!s || [done containsObject:k]) continue;
        [todo addObject:@[u, rel, @(s), k]]; total += s;
    }
    AZALog(@"☁️ multimedia nueva: %lu archivos, %.0f MB", (unsigned long)todo.count, total / 1048576.0);
    long long room = todo.count ? [c freeBytes] : -1;
    if (room >= 0 && (unsigned long long)room < total) {
        if (e) *e = AZAErr([NSString stringWithFormat:@"Los chats sí se guardaron, pero las fotos y videos pesan %@ y en %@ te quedan %@.",
                              [self size:total], c.name, [self size:room]],
                           [NSString stringWithFormat:@"Chats were saved, but photos and videos take %@ and %@ has %@ left.",
                              [self size:total], c.name, [self size:room]]);
        return NO;
    }
    for (NSUInteger i = 0; i < todo.count; ) @autoreleasepool {
        if (_stop) { if (e) *e = AZAErr(@"Quedó en pausa. Sigue la próxima vez que abras WhatsApp.", @"Paused. It continues next time you open WhatsApp."); return NO; }
        NSInteger n = [PREFS integerForKey:[@"aza_bk_part_" stringByAppendingString:c.name]] + 1;
        NSURL *dir = [AZABackup freshFolder:[NSString stringWithFormat:@"Multimedia %04ld", (long)n]];
        unsigned long long size = 0; NSMutableData *marks = [NSMutableData data];
        for (; i < todo.count && (!size || size + [todo[i][2] unsignedLongLongValue] <= kPart); i++) {
            NSURL *to = [dir URLByAppendingPathComponent:todo[i][1]];
            [NSFileManager.defaultManager createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            if (![NSFileManager.defaultManager copyItemAtURL:todo[i][0] toURL:to error:nil]) continue;   // lo borraron mientras tanto
            uint64_t k = [todo[i][3] unsignedLongLongValue]; [marks appendBytes:&k length:8]; size += [todo[i][2] unsignedLongLongValue];
        }
        if (!marks.length) continue;
        NSURL *z = [AZABackup zip:dir error:e];
        [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
        if (!z) return NO;
        unsigned long long before = sent;
        NSString *fid = [c upload:z name:z.lastPathComponent progress:^(double f) {
            [self say:[NSString stringWithFormat:T(@"Fotos y videos: %@ de %@", @"Photos and videos: %@ of %@"), [self size:before + (unsigned long long)(size * f)], [self size:total]]];
        } error:e];
        [NSFileManager.defaultManager removeItemAtURL:z error:nil];
        if (!fid) return NO;
        [raw appendData:marks];                      // solo se marca cuando ya llegó completa
        [raw writeToURL:store atomically:YES];
        [PREFS setInteger:n forKey:[@"aza_bk_part_" stringByAppendingString:c.name]];
        sent += size;
    }
    return YES;
}
- (NSString *)size:(unsigned long long)b { return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile]; }

#pragma mark Hacer

- (void)stop { _stop = YES; }

- (void)start:(BOOL)manual {
    id<AZACloud> c = [AZABackup linked];
    if (_running || !c) return;
    if (!_online || (self.wifiOnly && !_wifi)) {
        [self say:_online ? T(@"Esperando Wi-Fi.", @"Waiting for Wi-Fi.") : T(@"Sin internet.", @"No internet.")]; return;
    }
    _running = YES; _stop = NO; _tried = NSDate.date;
    UIApplication *app = UIApplication.sharedApplication;
    _bg = [app beginBackgroundTaskWithName:@"AZA respaldo" expirationHandler:^{ self->_stop = YES; [self endBG]; }];
    [self say:T(@"Copiando los chats…", @"Copying chats…")];
    AZALog(@"☁️ respaldo: empieza (%@) en %@", manual ? @"a mano" : @"automático", c.name);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *e = nil;
        NSURL *z = [self makeChats:&e];
        NSString *fid = z ? [c upload:z name:z.lastPathComponent progress:^(double f) {
            [self say:[NSString stringWithFormat:T(@"Subiendo los chats: %d%%", @"Uploading chats: %d%%"), (int)(f * 100)]];
        } error:&e] : nil;
        if (z) [NSFileManager.defaultManager removeItemAtURL:z error:nil];
        BOOL ok = fid != nil;
        if (ok) {   // quedarse con las 3 últimas copias; solo se borran archivos que subimos nosotros
            NSString *k = [@"aza_bk_files_" stringByAppendingString:c.name];
            NSMutableArray *ids = [([PREFS arrayForKey:k] ?: @[]) mutableCopy];
            [ids addObject:fid];
            while (ids.count > 3) { if (![ids.firstObject isEqual:fid]) [c remove:ids.firstObject]; [ids removeObjectAtIndex:0]; }
            [PREFS setObject:ids forKey:k];
            if (self.media) ok = [self sendMedia:c error:&e];
        }
        AZALog(@"☁️ respaldo: %@", ok ? @"completo" : e.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_running = NO;
            if (ok) [PREFS setObject:NSDate.date forKey:@"aza_bk_last"];
            [self say:ok ? nil : (e.localizedDescription ?: T(@"No se pudo completar.", @"Couldn't finish."))];
            [self endBG];
        });
    });
}
- (void)endBG {
    if (_bg == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier b = _bg; _bg = UIBackgroundTaskInvalid;
    [UIApplication.sharedApplication endBackgroundTask:b];
}
- (void)exportChats:(void (^)(NSURL *, NSString *))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *e = nil; NSURL *z = [self makeChats:&e];
        dispatch_async(dispatch_get_main_queue(), ^{ done(z, e.localizedDescription); });
    });
}
@end

#pragma mark - Pantalla

@implementation AZABackupController { BOOL _busy; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Respaldo en la nube", @"Cloud backup");
    [AZATheme styleTable:self.tableView];
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:kAZABackupChanged object:nil];
}
- (NSArray<NSArray *> *)freqs {
    return @[@[@0, T(@"Nunca", @"Never"), @"xmark.circle"], @[@1, T(@"Diario", @"Daily"), @"sun.max"],
             @[@7, T(@"Semanal", @"Weekly"), @"calendar"], @[@30, T(@"Mensual", @"Monthly"), @"calendar.circle"]];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? AZABackup.clouds.count : s == 1 ? 4 : 2; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[T(@"Dónde", @"Where"), T(@"Cada cuánto", @"How often"), T(@"Qué y cómo", @"What and how"), T(@"Ahora", @"Now")][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    AZABackup *b = AZABackup.shared;
    if (s == 1) return T(@"El iPhone no deja respaldar con WhatsApp cerrado: se hace solo al abrirlo, cuando ya toca.",
                         @"iPhone can't back up while WhatsApp is closed: it runs by itself when you open it and it's due.");
    if (s == 2) return T(@"Siempre van los chats, contactos, llamadas, etiquetas y stickers. De las fotos, videos y audios solo se sube lo nuevo.",
                         @"Chats, contacts, calls, labels and stickers are always included. For photos, videos and audio only new files are uploaded.");
    if (s != 3) return nil;
    if (b.status) return b.status;
    return b.last ? [T(@"Último respaldo: ", @"Last backup: ") stringByAppendingString:[NSDateFormatter localizedStringFromDate:b.last
                        dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]] : T(@"Todavía no hay respaldos.", @"No backups yet.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    AZABackup *b = AZABackup.shared; BOOL linked = [AZABackup linked] != nil; NSString *icon = nil;
    if (ip.section == 0) {
        id<AZACloud> x = AZABackup.clouds[ip.row]; icon = @"externaldrive.badge.icloud";
        c.textLabel.text = x.name;
        c.detailTextLabel.text = !x.available ? T(@"Próximamente", @"Coming soon") : x.account ?: T(@"Toca para vincular", @"Tap to link");
        c.textLabel.enabled = x.available;
        if (x.available && x.account) c.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if (ip.section == 1) {
        NSArray *f = [self freqs][ip.row]; c.textLabel.text = f[1]; icon = f[2];
        if (b.every == [f[0] integerValue]) c.accessoryType = UITableViewCellAccessoryCheckmark;
    } else if (ip.section == 2) {
        UISwitch *w = [UISwitch new]; w.onTintColor = [AZATheme accent]; w.tag = ip.row; w.on = ip.row ? b.wifiOnly : b.media;
        [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = w; c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = ip.row ? T(@"Solo con Wi-Fi", @"Wi-Fi only") : T(@"Fotos, videos y audios", @"Photos, videos and audio");
        icon = ip.row ? @"wifi" : @"photo.on.rectangle";
    } else if (ip.row == 0) {
        c.textLabel.text = b.running ? T(@"Detener", @"Stop") : T(@"Respaldar ahora", @"Back up now");
        c.textLabel.enabled = b.running || linked; icon = b.running ? @"stop.circle" : @"icloud.and.arrow.up";
    } else {
        c.textLabel.text = _busy ? T(@"Preparando…", @"Preparing…") : T(@"Guardar los chats en otra app", @"Save chats to another app");
        c.detailTextLabel.text = T(@"MEGA, Dropbox, Archivos…", @"MEGA, Dropbox, Files…"); icon = @"square.and.arrow.up";
    }
    c.imageView.image = [UIImage systemImageNamed:icon]; c.imageView.tintColor = [AZATheme accent];
    return c;
}
- (void)flip:(UISwitch *)w { if (w.tag) AZABackup.shared.wifiOnly = w.on; else AZABackup.shared.media = w.on; }
- (void)tell:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    AZABackup *b = AZABackup.shared;
    if (ip.section == 0) {
        id<AZACloud> x = AZABackup.clouds[ip.row];
        if (!x.available) return;
        if (!x.account) { [x linkFrom:self done:^(NSString *e) { [t reloadData]; if (e.length) [self tell:e]; }]; return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:x.account
            message:T(@"Los respaldos que ya subiste no se borran.", @"Backups already uploaded are not deleted.") preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:T(@"Desvincular", @"Unlink") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *y) { [b stop]; [x unlink]; [t reloadData]; }]];
        [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else if (ip.section == 1) {
        b.every = [[self freqs][ip.row][0] integerValue]; [t reloadData];
        if (b.every && ![AZABackup linked]) [self tell:T(@"Para que se haga solo, vincula primero una nube.", @"Link a cloud first so it can run by itself.")];
    } else if (ip.section == 3 && ip.row == 0) {
        if (b.running) [b stop]; else if ([AZABackup linked]) [b start:YES]; else [self tell:T(@"Vincula primero una nube.", @"Link a cloud first.")];
    } else if (ip.section == 3 && !_busy) {
        _busy = YES; [t reloadData];
        CGRect at = [t rectForRowAtIndexPath:ip];
        [b exportChats:^(NSURL *z, NSString *e) {
            self->_busy = NO; [t reloadData];
            if (!z) { [self tell:e]; return; }
            UIActivityViewController *v = [[UIActivityViewController alloc] initWithActivityItems:@[z] applicationActivities:nil];
            v.popoverPresentationController.sourceView = t; v.popoverPresentationController.sourceRect = at;
            v.completionWithItemsHandler = ^(UIActivityType y, BOOL done, NSArray *r, NSError *er) { [NSFileManager.defaultManager removeItemAtURL:z error:nil]; };
            [self presentViewController:v animated:YES completion:nil];
        }];
    }
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self.tableView]; }
@end
