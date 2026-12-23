#import "AZARestore.h"
#import "AZABackup.h"
#import "AZACloud.h"
#import "AZANotes.h"
#import "AZATheme.h"
#import "AZALog.h"
#import "AZAUnzip.h"
#import "AZASwap.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sqlite3.h>
#import <sys/stat.h>

// =====================================================================
// AZAWhats — Restaurar una copia
//  1. Se abre el .zip en una carpeta aparte y se comprueba que no esté dañado.
//  2. Se cierra WhatsApp. Las bases no se tocan mientras están en uso.
//  3. Al volver a abrir, antes de que WhatsApp las lea, las actuales pasan a
//     "aza-previo" y las de la copia ocupan su lugar.
//  4. Si WhatsApp no logra quedarse abierto con la copia, se deshace solo.
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
#define FM NSFileManager.defaultManager
static NSString *const kReady = @"aza-restaurar", *const kPrev = @"aza-previo", *const kPlan = @"plan.plist",
                      *const kTrash = @"aza-descartar", *const kFlag = @"mitad";
static BOOL gBusy, gApplied; static volatile BOOL gStop; static NSString *gStatus;

@interface AZARestorePicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, copy) void (^done)(NSURL *);
@end
@implementation AZARestorePicker
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)u { if (u.firstObject) self.done(u.firstObject); }
@end

@implementation AZARestore

+ (BOOL)busy { return gBusy; }
+ (NSString *)status { return gStatus; }
+ (void)stop { gStop = YES; }
+ (void)say:(NSString *)s {
    static NSString *last; @synchronized (self) { if (s == last || [s isEqualToString:last]) return; last = s; }
    dispatch_async(dispatch_get_main_queue(), ^{ gStatus = s; [[NSNotificationCenter defaultCenter] postNotificationName:kAZABackupChanged object:nil]; });
}
+ (NSURL *)container { return [[AZABackup manager] valueForKey:@"containerURL"]; }
+ (NSURL *)planAt:(NSURL *)container in:(NSString *)folder { return [[container URLByAppendingPathComponent:folder] URLByAppendingPathComponent:kPlan]; }
+ (BOOL)canUndo { NSURL *c = [self container]; return c && [FM fileExistsAtPath:[self planAt:c in:kPrev].path]; }

#pragma mark - Al abrir WhatsApp

// El cambio se hace en C (AZASwap) y aguanta cortes: si el iPhone se apaga a la mitad, al volver a abrir termina.
+ (BOOL)exchange:(NSDictionary<NSString *, NSString *> *)files container:(NSURL *)c from:(NSURL *)src keep:(NSURL *)keep flag:(NSURL *)flag {
    enum { MAXN = 32 }; const char *names[MAXN], *dst[MAXN]; int n = 0; NSMutableArray *hold = [NSMutableArray array];
    for (NSString *f in files) {
        if (n == MAXN || ![f isKindOfClass:NSString.class] || ![files[f] isKindOfClass:NSString.class]) return NO;
        NSURL *d = [c URLByAppendingPathComponent:files[f]];
        [FM createDirectoryAtURL:d.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [hold addObject:d.path]; [hold addObject:f];
        names[n] = f.fileSystemRepresentation; dst[n++] = d.path.fileSystemRepresentation;
    }
    return aza_exchange(names, dst, n, src.fileSystemRepresentation, keep.fileSystemRepresentation, flag.fileSystemRepresentation) && hold;
}
+ (BOOL)fresh:(NSURL *)dir { [FM removeItemAtURL:dir error:nil]; return [FM createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]; }

+ (void)applyIfReady:(NSURL *)c {
    static BOOL looked = NO;
    if (looked || ![c isKindOfClass:NSURL.class]) return;
    NSURL *ready = [c URLByAppendingPathComponent:kReady], *prev = [c URLByAppendingPathComponent:kPrev], *trash = [c URLByAppendingPathComponent:kTrash];
    NSURL *rp = [self planAt:c in:kReady], *pp = [self planAt:c in:kPrev];
    NSDictionary *plan = [NSDictionary dictionaryWithContentsOfURL:rp];
    NSMutableDictionary *st = [NSMutableDictionary dictionaryWithContentsOfURL:pp];
    if (!plan && !st) return;                     // otro objeto con otra carpeta, o nada pendiente
    looked = YES;
    BOOL (^save)(void) = ^BOOL{ return [st writeToURL:pp atomically:YES]; };
    NSString *phase = st[@"phase"];               // algo que se quedó a medias

    if (!phase && [plan[@"files"] isKindOfClass:NSDictionary.class]) {
        st = [@{ @"files": plan[@"files"], @"date": NSDate.date, @"tries": @1, @"phase": @"poner" } mutableCopy];
        if ([self fresh:prev] && save()) phase = @"poner";
        else { gStatus = T(@"No se pudo restaurar. Tus chats siguen como estaban.", @"Couldn't restore. Your chats are as they were."); [FM removeItemAtURL:ready error:nil]; return; }
    }
    if ([phase isEqual:@"poner"]) {
        [FM removeItemAtURL:rp error:nil];
        BOOL ok = [self exchange:st[@"files"] container:c from:ready keep:prev flag:[ready URLByAppendingPathComponent:kFlag]];
        if (ok) { [st removeObjectForKey:@"phase"]; if (!save()) return; }      // sin anotar no se borra nada: se repite al abrir
        else [FM removeItemAtURL:pp error:nil];
        [FM removeItemAtURL:ready error:nil];
        gApplied = ok;
        gStatus = ok ? T(@"Copia restaurada.", @"Copy restored.") : T(@"No se pudo restaurar. Tus chats siguen como estaban.", @"Couldn't restore. Your chats are as they were.");
        AZALog(@"♻️ restaurar: %@", ok ? @"bases cambiadas" : @"falló, todo quedó igual");
        return;
    }
    if (![st[@"files"] isKindOfClass:NSDictionary.class]) return;
    int tries = [st[@"tries"] intValue];          // 0 = ya se comprobó que abre bien
    BOOL asked = [st[@"undo"] boolValue], resume = [phase isEqual:@"quitar"];
    if (asked || resume || tries >= 3) {
        if (!resume) { st[@"phase"] = @"quitar"; if (![self fresh:trash] || !save()) return; }
        BOOL ok = [self exchange:st[@"files"] container:c from:prev keep:trash flag:[trash URLByAppendingPathComponent:kFlag]];
        if (ok) [FM removeItemAtURL:prev error:nil];
        else { [st removeObjectForKey:@"phase"]; [st removeObjectForKey:@"undo"]; st[@"tries"] = @0; if (!save()) return; }
        [FM removeItemAtURL:trash error:nil];
        gStatus = !ok ? T(@"No se pudo deshacer.", @"Couldn't undo.") : asked ? T(@"Volviste a los chats de antes.", @"You're back to your previous chats.")
            : T(@"WhatsApp no abría bien con esa copia, así que volví a tus chats de antes.", @"WhatsApp wouldn't open properly with that copy, so I put your previous chats back.");
        AZALog(@"♻️ deshacer (%@): %d", asked ? @"a mano" : @"solo", ok);
    } else if (tries) {
        st[@"tries"] = @(tries + 1); save(); gApplied = YES;
    } else if (-[st[@"date"] timeIntervalSinceNow] > 7 * 86400) {
        [FM removeItemAtURL:prev error:nil];      // a la semana ya no hace falta
    }
}

// Si aguanta abierto 12 segundos, o la persona sale de la app normalmente, la copia sirve
+ (void)good {
    NSURL *c = gApplied ? [self container] : nil; if (!c) return;
    gApplied = NO;
    NSMutableDictionary *st = [NSMutableDictionary dictionaryWithContentsOfURL:[self planAt:c in:kPrev]];
    if (!st || st[@"phase"]) return;
    st[@"tries"] = @0; [st writeToURL:[self planAt:c in:kPrev] atomically:YES];
    AZALog(@"♻️ la copia abre bien");
}
+ (void)load {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (gApplied) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self good]; });
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { [self good]; }];
}

#pragma mark - Preparar

static long long AZACount(NSURL *db, const char *sql) {
    sqlite3 *h = NULL; sqlite3_stmt *s = NULL; long long n = -1;
    if (sqlite3_open_v2(db.fileSystemRepresentation, &h, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
        sqlite3_busy_timeout(h, 5000);
        if (sqlite3_prepare_v2(h, sql, -1, &s, NULL) == SQLITE_OK && sqlite3_step(s) == SQLITE_ROW) n = sqlite3_column_int64(s, 0);
    }
    sqlite3_finalize(s); sqlite3_close(h);
    return n;
}
static BOOL AZAHealthy(NSURL *db) {
    sqlite3 *h = NULL; sqlite3_stmt *s = NULL; BOOL ok = NO;
    if (sqlite3_open_v2(db.fileSystemRepresentation, &h, SQLITE_OPEN_READWRITE, NULL) == SQLITE_OK
        && sqlite3_prepare_v2(h, "PRAGMA quick_check(1)", -1, &s, NULL) == SQLITE_OK && sqlite3_step(s) == SQLITE_ROW)
        ok = !strcmp((const char *)sqlite3_column_text(s, 0) ?: "", "ok");
    sqlite3_finalize(s); sqlite3_close(h);
    return ok;
}

static int AZAWhereDB(const char *name, uint64_t size, char *out, int cap, void *ctx) {
    NSDictionary *c = (__bridge NSDictionary *)ctx; NSString *file = [@(name) lastPathComponent];
    if (![c[@"names"] containsObject:file]) return 0;
    snprintf(out, (size_t)cap, "%s", [[c[@"dir"] URLByAppendingPathComponent:file] fileSystemRepresentation]);
    return 1;
}
// "Multimedia 0001/Mensajes/…": se pone en su sitio solo lo que falte
static int AZAWhereMedia(const char *name, uint64_t size, char *out, int cap, void *ctx) {
    if (gStop) return 0;
    NSDictionary<NSString *, NSURL *> *roots = (__bridge NSDictionary *)ctx;
    NSArray<NSString *> *p = [@(name) componentsSeparatedByString:@"/"];
    if (p.count < 3 || !roots[p[1]] || [p containsObject:@".."]) return 0;
    NSURL *u = [roots[p[1]] URLByAppendingPathComponent:[[p subarrayWithRange:NSMakeRange(2, p.count - 2)] componentsJoinedByString:@"/"]];
    struct stat st;
    if (!stat(u.fileSystemRepresentation, &st) && (uint64_t)st.st_size == size) return 0;
    if ([FM fileExistsAtPath:u.path]) return 0;          // hay otro distinto: manda el del teléfono
    [FM createDirectoryAtURL:u.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    snprintf(out, (size_t)cap, "%s", u.fileSystemRepresentation);
    return 1;
}

+ (void)end:(NSString *)msg { dispatch_async(dispatch_get_main_queue(), ^{ gBusy = NO; UIApplication.sharedApplication.idleTimerDisabled = NO; [self say:msg]; [[NSNotificationCenter defaultCenter] postNotificationName:kAZABackupChanged object:nil]; }); }
+ (void)begin:(NSString *)msg { gBusy = YES; gStop = NO; UIApplication.sharedApplication.idleTimerDisabled = YES; [self say:msg]; }

// Deja la copia lista en la carpeta de WhatsApp y pregunta. Fuera del hilo principal.
+ (void)prepare:(NSURL *)zip from:(UIViewController *)vc {
    [self say:T(@"Revisando la copia…", @"Checking the copy…")];
    NSURL *c = [self container], *ready = [c URLByAppendingPathComponent:kReady];
    NSMutableDictionary *files = [NSMutableDictionary dictionary];       // nombre -> ruta dentro del contenedor
    NSString *base = [c.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"];
    for (NSURL *u in [AZABackup databases]) {
        NSString *p = [u.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path stringByAppendingPathComponent:u.lastPathComponent];
        if ([p hasPrefix:base]) files[u.lastPathComponent] = [p substringFromIndex:base.length];
    }
    [FM removeItemAtURL:ready error:nil];
    if (!c || !files[@"ChatStorage.sqlite"] || ![FM createDirectoryAtURL:ready withIntermediateDirectories:YES attributes:nil error:nil]) {
        [self end:T(@"No encontré dónde guarda WhatsApp los chats.", @"Couldn't find where WhatsApp keeps the chats.")]; return;
    }
    NSDictionary *ctx = @{ @"dir": ready, @"names": [files.allKeys arrayByAddingObject:@"info.json"] };
    int n = azaunzip(zip.fileSystemRepresentation, AZAWhereDB, (__bridge void *)ctx);
    NSDictionary *info = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[ready URLByAppendingPathComponent:@"info.json"]] ?: NSData.data options:0 error:nil];
    NSURL *chat = [ready URLByAppendingPathComponent:@"ChatStorage.sqlite"];
    NSString *bad = nil;
    if (n < 0) bad = T(@"Ese archivo está dañado o no hay espacio para abrirlo.", @"That file is damaged or there's no space to open it.");
    else if (![info isKindOfClass:NSDictionary.class] || ![info[@"app"] isEqual:@"AZAWhats"] || ![FM fileExistsAtPath:chat.path])
        bad = T(@"Ese archivo no es una copia de chats de AZAWhats.", @"That file isn't an AZAWhats chat copy.");
    long long there = bad ? -1 : AZACount(chat, "SELECT COUNT(*) FROM ZWAMESSAGE");
    for (NSString *f in files.allKeys) {
        NSURL *u = [ready URLByAppendingPathComponent:f];
        if (![FM fileExistsAtPath:u.path]) [files removeObjectForKey:f];                     // no viene en la copia: se queda la actual
        else if (!bad && !AZAHealthy(u)) bad = T(@"La copia está dañada, no la voy a usar.", @"The copy is damaged, I won't use it.");
        for (NSString *x in @[@"-wal", @"-shm"]) [FM removeItemAtPath:[u.path stringByAppendingString:x] error:nil];
    }
    if (!bad && there < 0) bad = T(@"La copia no tiene mensajes que pueda leer.", @"The copy has no messages I can read.");
    if (bad) { [FM removeItemAtURL:ready error:nil]; AZALog(@"♻️ copia rechazada: %@", bad); [self end:bad]; return; }
    long long here = AZACount([c URLByAppendingPathComponent:files[@"ChatStorage.sqlite"]], "SELECT COUNT(*) FROM ZWAMESSAGE");
    AZALog(@"♻️ copia lista: %lld mensajes (ahora %lld), %lu bases", there, here, (unsigned long)files.count);

    NSNumberFormatter *nf = [NSNumberFormatter new]; nf.numberStyle = NSNumberFormatterDecimalStyle;
    NSString *msg = [NSString stringWithFormat:T(@"Copia del %@ con %@ mensajes.\nAhora tienes %@.\n\nLo que recibiste después de esa copia dejará de verse en este iPhone. Podrás deshacerlo durante 7 días.\n\nWhatsApp se va a cerrar: vuelve a abrirlo tú.",
                                                 @"Copy from %@ with %@ messages.\nYou now have %@.\n\nAnything received after that copy will no longer show on this iPhone. You can undo it for 7 days.\n\nWhatsApp will close: open it again yourself."),
                     info[@"fecha"], [nf stringFromNumber:@(there)], here < 0 ? @"?" : [nf stringFromNumber:@(here)]];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Restaurar esta copia?", @"Restore this copy?") message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [FM removeItemAtURL:ready error:nil]; [self end:nil]; }]];
        [a addAction:[UIAlertAction actionWithTitle:T(@"Restaurar", @"Restore") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            NSArray *q = info[@"respuestas"];
            if (![AZAQuick all].count && [q isKindOfClass:NSArray.class]) {
                NSMutableArray *good = [NSMutableArray array];
                for (NSDictionary *i in q) if ([i isKindOfClass:NSDictionary.class] && [i[@"key"] isKindOfClass:NSString.class] && [i[@"text"] isKindOfClass:NSString.class])
                    [good addObject:@{ @"key": i[@"key"], @"text": i[@"text"] }];
                [AZAQuick save:good];
            }
            if ([@{ @"files": files } writeToURL:[self planAt:c in:kReady] atomically:YES]) [self close];
            else { [FM removeItemAtURL:ready error:nil]; [self end:T(@"No pude preparar la restauración.", @"Couldn't prepare the restore.")]; }
        }]];
        if (!vc.viewIfLoaded.window) { [FM removeItemAtURL:ready error:nil]; [self end:T(@"Saliste de la pantalla, no se restauró nada.", @"You left the screen, nothing was restored.")]; return; }
        [vc presentViewController:a animated:YES completion:nil];
    });
}

+ (void)close {
    [[NSUserDefaults standardUserDefaults] synchronize];
    UIApplication *app = UIApplication.sharedApplication; SEL home = NSSelectorFromString(@"suspend");
    if ([app respondsToSelector:home]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [app performSelector:home];
#pragma clang diagnostic pop
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
}

#pragma mark - Desde dónde

+ (long long)space { return [[FM attributesOfFileSystemForPath:NSHomeDirectory() error:nil][NSFileSystemFreeSize] longLongValue]; }
+ (NSString *)size:(NSNumber *)n { return [NSByteCountFormatter stringFromByteCount:n.longLongValue countStyle:NSByteCountFormatterCountStyleFile]; }

+ (void)fromCloud:(UIViewController *)vc {
    id<AZACloud> c = [AZABackup linked];
    [self begin:T(@"Buscando tus copias…", @"Looking for your copies…")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *e = nil; NSMutableArray *found = [NSMutableArray array]; NSArray *all = [c list:&e];
        for (NSDictionary *f in all) if ([f[@"name"] hasPrefix:@"Chats "] && [f[@"name"] hasSuffix:@".zip"]) [found addObject:f];
        if (!all || !found.count) { [self end:all ? T(@"No hay copias de chats en esa nube.", @"There are no chat copies in that cloud.") : e.localizedDescription]; return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Cuál copia?", @"Which copy?") message:nil preferredStyle:UIAlertControllerStyleAlert];
            for (NSDictionary *f in [found subarrayWithRange:NSMakeRange(0, MIN(found.count, 6))]) {
                NSString *day = [[f[@"name"] stringByDeletingPathExtension] substringFromIndex:6];
                [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ · %@", day, [self size:f[@"size"]]] style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *x) { [self get:f cloud:c from:vc]; }]];
            }
            [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [self end:nil]; }]];
            if (!vc.viewIfLoaded.window) { [self end:nil]; return; }
            [vc presentViewController:a animated:YES completion:nil];
        });
    });
}
+ (void)get:(NSDictionary *)f cloud:(id<AZACloud>)c from:(UIViewController *)vc {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if ([self space] < [f[@"size"] longLongValue] * 5) { [self end:T(@"No hay espacio en el iPhone para restaurar.", @"Not enough space on the iPhone to restore.")]; return; }
        NSURL *z = [[AZABackup freshFolder:@"bajar"] URLByAppendingPathComponent:@"copia.zip"]; NSError *e = nil;
        BOOL ok = [c download:f[@"id"] to:z progress:^BOOL(double p) {
            [self say:[NSString stringWithFormat:T(@"Bajando la copia: %d%%", @"Downloading the copy: %d%%"), (int)(p * 100)]]; return !gStop;
        } error:&e];
        if (ok) [self prepare:z from:vc]; else [self end:e.localizedDescription];
        [FM removeItemAtURL:z.URLByDeletingLastPathComponent error:nil];
    });
}

+ (void)fromFile:(UIViewController *)vc {
    static AZARestorePicker *keep; keep = [AZARestorePicker new];
    keep.done = ^(NSURL *u) {
        [self begin:T(@"Abriendo el archivo…", @"Opening the file…")];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if ([u.lastPathComponent hasPrefix:@"Multimedia"]) {
                int n = azaunzip(u.fileSystemRepresentation, AZAWhereMedia, (__bridge void *)[AZABackup mediaRoots]);
                [self end:n < 0 ? T(@"Ese archivo está dañado.", @"That file is damaged.")
                                : [NSString stringWithFormat:T(@"Recuperé %d archivos. Cierra y abre WhatsApp para verlos.", @"Recovered %d files. Close and open WhatsApp to see them."), n]];
            } else [self prepare:u from:vc];
            [FM removeItemAtURL:u error:nil];        // es la copia temporal que hace iOS, no el original
        });
    };
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeZIP] asCopy:YES];
    p.delegate = keep;
    [vc presentViewController:p animated:YES completion:nil];
}

+ (void)mediaFromCloud:(UIViewController *)vc {
    id<AZACloud> c = [AZABackup linked];
    [self begin:T(@"Buscando fotos y videos…", @"Looking for photos and videos…")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *e = nil; NSArray *all = [c list:&e]; NSMutableArray *parts = [NSMutableArray array];
        for (NSDictionary *f in all) if ([f[@"name"] hasPrefix:@"Multimedia "]) [parts addObject:f];
        if (!all || !parts.count) { [self end:all ? T(@"No hay fotos, videos ni llamadas en esa nube.", @"There are no photos, videos or calls in that cloud.") : e.localizedDescription]; return; }
        [parts sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
        NSDictionary *roots = [AZABackup mediaRoots]; int total = 0; NSUInteger i = 0; NSString *why = nil;
        for (NSDictionary *f in parts) @autoreleasepool {
            i++;
            if ([self space] < [f[@"size"] longLongValue] * 3) { why = T(@"No hay más espacio en el iPhone.", @"No more space on the iPhone."); break; }
            NSURL *z = [[AZABackup freshFolder:@"bajar"] URLByAppendingPathComponent:@"parte.zip"]; NSError *pe = nil;
            BOOL ok = [c download:f[@"id"] to:z progress:^BOOL(double p) {
                [self say:[NSString stringWithFormat:T(@"Parte %lu de %lu: %d%%", @"Part %lu of %lu: %d%%"), (unsigned long)i, (unsigned long)parts.count, (int)(p * 100)]]; return !gStop;
            } error:&pe];
            int n = ok ? azaunzip(z.fileSystemRepresentation, AZAWhereMedia, (__bridge void *)roots) : -1;
            [FM removeItemAtURL:z.URLByDeletingLastPathComponent error:nil];
            if (n > 0) total += n;
            if (n < 0) { why = pe.localizedDescription ?: T(@"Una parte está dañada.", @"One part is damaged."); if (gStop) break; }
        }
        NSString *s = [NSString stringWithFormat:T(@"Recuperé %d archivos. Cierra y abre WhatsApp para verlos.", @"Recovered %d files. Close and open WhatsApp to see them."), total];
        AZALog(@"♻️ multimedia: %d archivos. %@", total, why ?: @"");
        [self end:why ? [NSString stringWithFormat:@"%@ %@", why, s] : s];
    });
}

+ (void)undo:(UIViewController *)vc {
    NSURL *pp = [self planAt:[self container] in:kPrev]; NSMutableDictionary *old = [NSMutableDictionary dictionaryWithContentsOfURL:pp];
    if (!old) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Volver a los chats de antes?", @"Go back to your previous chats?")
        message:T(@"Lo que recibiste después de restaurar dejará de verse en este iPhone. WhatsApp se va a cerrar: vuelve a abrirlo tú.",
                  @"Anything received after restoring will no longer show on this iPhone. WhatsApp will close: open it again yourself.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Deshacer", @"Undo") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        old[@"undo"] = @YES; if ([old writeToURL:pp atomically:YES]) [self close]; }]];
    [vc presentViewController:a animated:YES completion:nil];
}
@end
