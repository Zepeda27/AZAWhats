#import "AZABackup.h"
#import "AZACloud.h"
#import "AZARestore.h"
#import "AZANotes.h"
#import "AZAVault.h"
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
- (NSURL *)stickerAssetURL;
- (NSURL *)wallpaperDirectoryURL;
- (NSURL *)signalDatabaseURL;
- (NSArray<NSURL *> *)consumerBackedUpDatabaseURLsIncludingChatDBURL:(BOOL)chat;
@end

// WhatsApp crea uno de estos al abrirse: guardamos los que haya para saber dónde están los chats
static NSMutableArray *gManagers;
static id (*gInit)(id, SEL, id);
static id AZAInit(id self, SEL _cmd, id url) {
    id x = gInit(self, _cmd, url);
    // Si hay una restauración preparada se aplica aquí: nadie ha abierto todavía las bases,
    // porque para saber dónde están hace falta este objeto.
    if (x) [AZARestore applyIfReady:[x containerURL]];
    if (x) @synchronized (gManagers) { if (gManagers.count < 8) [gManagers addObject:x]; }
    return x;
}
__attribute__((constructor)) static void AZABackupHook(void) {
    gManagers = [NSMutableArray array];
    Method m = class_getInstanceMethod(objc_getClass("WALocalStorageURLManager"), NSSelectorFromString(@"initWithContainerURL:"));
    if (m) { gInit = (id (*)(id, SEL, id))method_getImplementation(m); method_setImplementation(m, (IMP)AZAInit); }
    (void)[AZABackup shared];
}

@implementation AZABackup { volatile BOOL _stop; UIBackgroundTaskIdentifier _bg; nw_path_monitor_t _net; BOOL _online, _wifi; NSDate *_tried; NSString *_said; BOOL _paused; }

+ (instancetype)shared { static AZABackup *x; static dispatch_once_t o; dispatch_once(&o, ^{ x = [self new]; }); return x; }
- (instancetype)init {
    if ((self = [super init])) {
        _bg = UIBackgroundTaskInvalid;
        // Restos de una vez que se cerró la app a media copia
        NSString *left = [NSTemporaryDirectory() stringByAppendingPathComponent:@"aza-respaldo"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [NSFileManager.defaultManager removeItemAtPath:left error:nil]; });
        [PREFS registerDefaults:@{ @"aza_bk_wifi": @YES, @"aza_bk_media": @YES, @"aza_bk_calls": @YES }];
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
- (BOOL)calls { return [PREFS boolForKey:@"aza_bk_calls"]; }
- (void)setCalls:(BOOL)v { [PREFS setBool:v forKey:@"aza_bk_calls"]; }
- (NSDate *)last { return [PREFS objectForKey:@"aza_bk_last"]; }
+ (NSArray<id<AZACloud>> *)clouds { return @[AZAMega.shared, AZADropbox.shared]; }
+ (id)linked { for (id<AZACloud> c in [self clouds]) if (c.available && c.account) return c; return nil; }

- (void)say:(NSString *)s {
    @synchronized (self) { if (s && [s isEqualToString:_said]) return; _said = s; }
    dispatch_async(dispatch_get_main_queue(), ^{ self->_status = s; [[NSNotificationCenter defaultCenter] postNotificationName:kAZABackupChanged object:nil]; });
}

- (void)checkSchedule {
    if (_running || AZARestore.busy || !self.every || ![AZABackup linked] || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (!_online || (self.wifiOnly && !_wifi)) return;
    if (_tried && -_tried.timeIntervalSinceNow < 1800) return;           // si falló, no insistir enseguida
    if (self.due.timeIntervalSinceNow > 0) return;
    [self start:NO];
}
- (NSDate *)due {
    if (!self.every || !self.last) return nil;
    BOOL month = self.every == 30;
    return [NSCalendar.currentCalendar dateByAddingUnit:month ? NSCalendarUnitMonth : NSCalendarUnitDay value:month ? 1 : self.every toDate:self.last options:0];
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
+ (NSArray<NSURL *> *)databases {
    id m = [self manager]; NSMutableArray *out = [NSMutableArray array];
    if (!m) return out;
    NSArray *all = [m respondsToSelector:@selector(consumerBackedUpDatabaseURLsIncludingChatDBURL:)]
                 ? [m consumerBackedUpDatabaseURLsIncludingChatDBURL:YES] : @[[self find:@"ChatStorage.sqlite" in:m]];
    NSString *secret = [m respondsToSelector:@selector(signalDatabaseURL)] ? [m signalDatabaseURL].lastPathComponent : @"Axolotl.sqlite";
    for (NSURL *u in all)
        if ([u isKindOfClass:NSURL.class] && ![u.lastPathComponent isEqual:secret] && ![u.lastPathComponent isEqual:@"Axolotl.sqlite"]) [out addObject:u];
    return out;
}
+ (NSDictionary<NSString *, NSURL *> *)mediaRoots {
    id m = [self manager]; NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if ([m respondsToSelector:@selector(messageDirectoryURLInAppGroup)]) d[@"Mensajes"] = [m messageDirectoryURLInAppGroup];
    if ([m respondsToSelector:@selector(stickerAssetURL)]) d[@"Stickers"] = [m stickerAssetURL];
    if ([m respondsToSelector:@selector(wallpaperDirectoryURL)]) d[@"Fondos"] = [m wallpaperDirectoryURL];
    d[@"Llamadas"] = [NSURL fileURLWithPath:[AZAVault folder:@"Llamadas"] isDirectory:YES];       // las grabadas con AZAWhats
    return d;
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
    for (NSURL *u in [AZABackup databases]) {
        if (![NSFileManager.defaultManager fileExistsAtPath:u.path]) continue;
        NSURL *to = [dir URLByAppendingPathComponent:u.lastPathComponent];
        if ([AZABackup copyDB:u to:to]) [got addObject:u.lastPathComponent];
        else { [NSFileManager.defaultManager removeItemAtURL:to error:nil]; AZALog(@"☁️ no pude copiar %@", u.lastPathComponent); }
    }
    if (![got containsObject:@"ChatStorage.sqlite"]) {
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
    NSURL *store = [self doneFile:c];
    NSMutableData *raw = [NSMutableData dataWithContentsOfURL:store] ?: [NSMutableData data];
    NSMutableSet *done = [NSMutableSet set];
    const uint64_t *p = raw.bytes; for (NSUInteger i = 0; i < raw.length / 8; i++) [done addObject:@(p[i])];

    NSArray *keys = @[NSURLFileSizeKey, NSURLIsRegularFileKey];
    NSMutableArray<NSArray *> *todo = [NSMutableArray array]; unsigned long long total = 0, sent = 0;
    NSDictionary<NSString *, NSURL *> *roots = [AZABackup mediaRoots];
    for (NSString *top in roots) {
        if (!([top isEqual:@"Llamadas"] ? self.calls : self.media)) continue;
        NSString *base = [roots[top].URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"];
        for (NSURL *x in [NSFileManager.defaultManager enumeratorAtURL:roots[top] includingPropertiesForKeys:keys
                              options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]) {
            NSURL *u = x.URLByResolvingSymlinksInPath;
            NSDictionary *v = [u resourceValuesForKeys:keys error:nil];
            if (![v[NSURLIsRegularFileKey] boolValue] || ![u.path hasPrefix:base]) continue;
            NSString *rel = [u.path substringFromIndex:base.length];
            if ([rel hasPrefix:@"tmp"] || [rel hasSuffix:@".tmp"] || [rel hasSuffix:@".enc"]) continue;
            rel = [NSString stringWithFormat:@"%@/%@", top, rel];
            unsigned long long s = [v[NSURLFileSizeKey] unsignedLongLongValue]; NSNumber *k = AZAMark(rel, s);
            if (!s || [done containsObject:k]) continue;
            [todo addObject:@[u, rel, @(s), k]]; total += s;
        }
    }
    AZALog(@"☁️ archivos nuevos: %lu, %.0f MB", (unsigned long)todo.count, total / 1048576.0);
    long long room = todo.count ? [c freeBytes] : -1;
    if (room >= 0 && (unsigned long long)room < total) {
        if (e) *e = AZAErr([NSString stringWithFormat:@"Los chats sí se guardaron, pero los demás archivos pesan %@ y en %@ te quedan %@.",
                              [self size:total], c.name, [self size:room]],
                           [NSString stringWithFormat:@"Chats were saved, but the other files take %@ and %@ has %@ left.",
                              [self size:total], c.name, [self size:room]]);
        return NO;
    }
    for (NSUInteger i = 0; i < todo.count; ) @autoreleasepool {
        if (_stop) { if (e) *e = AZAErr(@"Quedó en pausa. Sigue la próxima vez que abras WhatsApp.", @"Paused. It continues next time you open WhatsApp."); return NO; }
        NSInteger n = [PREFS integerForKey:[@"aza_bk_part_" stringByAppendingString:c.name]] + 1;
        NSURL *dir = [AZABackup freshFolder:[NSString stringWithFormat:@"Multimedia %04ld", (long)n]];
        unsigned long long size = 0; NSMutableData *marks = [NSMutableData data];
        for (; i < todo.count && marks.length < 8 * 20000 && (!size || size + [todo[i][2] unsignedLongLongValue] <= kPart); i++) {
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
        NSString *fid = [c upload:z name:z.lastPathComponent progress:^BOOL(double f) {
            self->_progress = total ? (before + size * f) / total : 0;
            [self say:[NSString stringWithFormat:self.media ? T(@"Fotos, videos y llamadas: %@ de %@", @"Photos, videos and calls: %@ of %@") : T(@"Llamadas: %@ de %@", @"Calls: %@ of %@"), [self size:before + (unsigned long long)(size * f)], [self size:total]]];
            return !self->_stop;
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
    if (_running || !c || AZARestore.busy) return;
    if (!_online || (self.wifiOnly && !_wifi)) {
        [self say:_online ? T(@"Esperando Wi-Fi.", @"Waiting for Wi-Fi.") : T(@"Sin internet.", @"No internet.")]; return;
    }
    _running = YES; _stop = _paused = NO; _tried = NSDate.date; _progress = 0;
    UIApplication *app = UIApplication.sharedApplication;
    _bg = [app beginBackgroundTaskWithName:@"AZA respaldo" expirationHandler:^{ self->_stop = YES; self->_paused = YES; [self endBG]; }];
    if (manual) app.idleTimerDisabled = YES;
    [self say:T(@"Copiando los chats…", @"Copying chats…")];
    AZALog(@"☁️ respaldo: empieza (%@) en %@", manual ? @"a mano" : @"automático", c.name);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *e = nil;
        // Si se cortó a media subida de fotos, no volver a mandar los chats que se acaban de guardar
        NSDate *sent = [PREFS objectForKey:@"aza_bk_chats"];
        BOOL files = self.media || self.calls, recent = !manual && files && sent && -sent.timeIntervalSinceNow < 6 * 3600 && (!self.last || [self.last compare:sent] == NSOrderedAscending);
        NSURL *z = recent ? nil : [self makeChats:&e];
        NSString *fid = z ? [c upload:z name:z.lastPathComponent progress:^BOOL(double f) {
            self->_progress = f;
            [self say:[NSString stringWithFormat:T(@"Subiendo los chats: %d%%", @"Uploading chats: %d%%"), (int)(f * 100)]];
            return !self->_stop;
        } error:&e] : nil;
        if (z) [NSFileManager.defaultManager removeItemAtURL:z error:nil];
        BOOL ok = recent || fid;
        if (fid) {   // quedarse con las 3 últimas copias; solo se borran archivos que subimos nosotros
            NSString *k = [@"aza_bk_files_" stringByAppendingString:c.name];
            NSMutableArray *ids = [([PREFS arrayForKey:k] ?: @[]) mutableCopy];
            [ids addObject:fid];
            while (ids.count > 3) { if (![ids.firstObject isEqual:fid]) [c remove:ids.firstObject]; [ids removeObjectAtIndex:0]; }
            [PREFS setObject:ids forKey:k];
            [PREFS setObject:NSDate.date forKey:@"aza_bk_chats"];
        }
        if (ok && files) ok = [self sendMedia:c error:&e];
        AZALog(@"☁️ respaldo: %@", ok ? @"completo" : e.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_running = NO;
            if (manual) UIApplication.sharedApplication.idleTimerDisabled = NO;
            if (self->_paused) self->_tried = nil;        // lo cortó iOS: seguir la próxima vez que se abra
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
