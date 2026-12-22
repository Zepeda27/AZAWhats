#import "AZACloud.h"
#import "AZACrypt.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <Security/Security.h>
#import <fcntl.h>
#import <unistd.h>

// =====================================================================
// MEGA. Los archivos se cifran en el teléfono antes de salir, como hace su app.
// La contraseña solo se usa para entrar y no se guarda: en el llavero queda
// la sesión y la clave maestra. Protocolo comparado con go-mega (el de rclone).
// =====================================================================

static NSString *const kFolder = @"AZAWhats";

static NSString *AZAEnc(const void *b, size_t n) {
    NSString *s = [[NSData dataWithBytes:b length:n] base64EncodedStringWithOptions:0];
    s = [[s stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}
static NSData *AZADec(id s) {
    if (![s isKindOfClass:NSString.class]) return nil;
    s = [[s stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while ([s length] % 4) s = [s stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:s options:0];
}
static NSString *AZARequestID(void) { uint8_t r[8] = {0}; (void)SecRandomCopyBytes(kSecRandomDefault, 8, r); return [AZAEnc(r, 8) substringToIndex:10]; }

@implementation AZAMega { NSString *_sid; NSData *_mk; NSMutableDictionary<NSString *, NSData *> *_keys; uint32_t _seq; NSLock *_lock; }

+ (instancetype)shared { static AZAMega *x; static dispatch_once_t o; dispatch_once(&o, ^{ x = [self new]; }); return x; }
- (instancetype)init { if ((self = [super init])) { _keys = [NSMutableDictionary dictionary]; _seq = arc4random(); _lock = [NSLock new]; } return self; }
- (NSString *)name { return @"MEGA"; }
- (BOOL)available { return YES; }
- (NSString *)account { return AZASecret(@"mega")[@"account"]; }
- (void)unlink {
    if ([self open]) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self api:@{ @"a": @"sml" } error:nil]; [self forget]; });
    AZASetSecret(@"mega", nil);
}
- (void)forget { _sid = nil; _mk = nil; }
- (BOOL)open {
    if (_sid && _mk) return YES;
    NSDictionary *s = AZASecret(@"mega"); NSData *k = AZADec(s[@"mk"]);
    if (!s[@"sid"] || k.length != 16) return NO;
    _mk = k; _sid = s[@"sid"];
    return YES;
}

#pragma mark API

static NSError *AZAMegaErr(NSInteger c) {
    switch (c) {
        case -9:  return [NSError errorWithDomain:@"MEGA" code:c userInfo:AZAErr(@"No existe esa cuenta o la contraseña no es correcta.", @"That account doesn't exist or the password is wrong.").userInfo];
        case -26: return [NSError errorWithDomain:@"MEGA" code:c userInfo:AZAErr(@"MEGA pide el código de verificación.", @"MEGA asks for the verification code.").userInfo];
        case -5:  return [NSError errorWithDomain:@"MEGA" code:c userInfo:AZAErr(@"El código no es correcto.", @"The code is not correct.").userInfo];
        case -13: return AZAErr(@"Falta confirmar esa cuenta de MEGA desde el correo.", @"That MEGA account still needs to be confirmed by email.");
        case -15: return [NSError errorWithDomain:@"MEGA" code:c userInfo:AZAErr(@"MEGA cerró la sesión. Vuelve a vincular la cuenta.", @"MEGA closed the session. Link the account again.").userInfo];
        case -16: return AZAErr(@"MEGA tiene bloqueada esa cuenta.", @"MEGA has blocked that account.");
        case -17: case -24: return AZAErr(@"Tu MEGA está lleno o llegaste al límite de transferencia.", @"Your MEGA is full or you hit the transfer limit.");
        case -6:  return AZAErr(@"Demasiados intentos. Espera una hora y prueba otra vez.", @"Too many attempts. Wait an hour and try again.");
        default:  return AZAErr([NSString stringWithFormat:@"MEGA respondió con el error %ld.", (long)c], [NSString stringWithFormat:@"MEGA replied with error %ld.", (long)c]);
    }
}

- (id)api:(NSDictionary *)cmd error:(NSError **)e {
    NSData *body = [NSJSONSerialization dataWithJSONObject:@[cmd] options:0 error:nil];
    [_lock lock]; uint32_t n = _seq++; [_lock unlock];
    NSString *u = [NSString stringWithFormat:@"https://g.api.mega.co.nz/cs?id=%u", n];
    if (_sid) u = [u stringByAppendingFormat:@"&sid=%@", _sid];
    NSString *cash = nil; NSError *last = nil;
    for (int i = 0; i < 6; i++) {
        if (i && !cash) [NSThread sleepForTimeInterval:MIN(16, 1 << (i - 1))];
        NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
        r.HTTPMethod = @"POST"; r.HTTPBody = body;
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        if (cash) [r setValue:cash forHTTPHeaderField:@"X-Hashcash"];
        cash = nil;
        NSHTTPURLResponse *h = nil; NSData *d = AZAFetch(r, nil, &h, &last);
        if (!d) continue;
        if (h.statusCode == 402) {      // MEGA pide una prueba de trabajo contra robots
            NSArray *p = [[h valueForHTTPHeaderField:@"X-Hashcash"] componentsSeparatedByString:@":"];
            NSData *t = p.count == 4 && [p[0] isEqual:@"1"] ? AZADec(p[3]) : nil; uint8_t x[4];
            if (t && aza_hashcash(t.bytes, t.length, [p[1] intValue], x, NULL)) cash = [NSString stringWithFormat:@"1:%@:%@", p[3], AZAEnc(x, 4)];
            continue;
        }
        if (h.statusCode != 200) { last = AZAErr(@"MEGA no responde.", @"MEGA is not responding."); continue; }
        id j = [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingFragmentsAllowed error:nil];
        if ([j isKindOfClass:NSArray.class]) j = [j firstObject];
        if ([j isKindOfClass:NSNumber.class] && [j integerValue] < 0) {
            NSInteger c = [j integerValue]; last = AZAMegaErr(c);
            if (c == -3 || c == -4) continue;                       // "inténtalo de nuevo"
            AZALog(@"☁️ MEGA %@: %ld", cmd[@"a"], (long)c);
            if (c == -15 && _sid) { [self forget]; AZASetSecret(@"mega", nil); }
            if (e) *e = last;
            return nil;
        }
        if (j) return j;
        last = AZAErr(@"MEGA mandó una respuesta que no entiendo.", @"MEGA sent a reply I don't understand.");
    }
    if (e) *e = last ?: AZAErr(@"MEGA no responde.", @"MEGA is not responding.");
    return nil;
}

#pragma mark Entrar

- (NSError *)login:(NSString *)mail password:(NSString *)pass code:(NSString *)code {
    NSError *e = nil; [self forget];
    mail = mail.lowercaseString;
    NSDictionary *pre = [self api:@{ @"a": @"us0", @"user": mail } error:&e];
    if (![pre isKindOfClass:NSDictionary.class]) return e ?: AZAMegaErr(-9);
    uint8_t key[16], auth[16]; NSMutableDictionary *m = [@{ @"a": @"us", @"user": mail } mutableCopy];
    if ([pre[@"v"] intValue] == 2) {
        NSData *salt = AZADec(pre[@"s"]); if (!salt.length) return AZAMegaErr(-9);
        aza_mega_derive_v2(pass.UTF8String, salt.bytes, salt.length, key, auth);
        uint8_t sek[16]; (void)SecRandomCopyBytes(kSecRandomDefault, 16, sek);
        m[@"uh"] = AZAEnc(auth, 16); m[@"sek"] = AZAEnc(sek, 16);
    } else {
        aza_mega_derive_v1(pass.UTF8String, mail.UTF8String, key, auth);
        m[@"uh"] = AZAEnc(auth, 8);
    }
    if (code.length) m[@"mfa"] = code;
    NSDictionary *r = [self api:m error:&e];
    if (![r isKindOfClass:NSDictionary.class]) return e;
    NSData *k = AZADec(r[@"k"]), *priv = AZADec(r[@"privk"]), *csid = AZADec(r[@"csid"]);
    if (k.length != 16 || !priv.length || !csid.length) return AZAMegaErr(-13);
    NSMutableData *mk = [NSMutableData dataWithLength:16], *pk = [NSMutableData dataWithLength:priv.length & ~(NSUInteger)15];
    aza_ecb(0, key, k.bytes, mk.mutableBytes, 16);
    aza_ecb(0, mk.bytes, priv.bytes, pk.mutableBytes, pk.length);
    uint8_t sid[43]; int ok = aza_mega_session(pk.bytes, pk.length, csid.bytes, csid.length, sid);
    memset(key, 0, 16); [pk resetBytesInRange:NSMakeRange(0, pk.length)];
    if (!ok) return AZAErr(@"No pude abrir la sesión de MEGA.", @"Couldn't open the MEGA session.");
    _mk = mk; _sid = AZAEnc(sid, 43);

    // Carpeta "AZAWhats": usar la que ya exista o crearla
    NSString *root = nil, *folder = nil;
    NSDictionary *f = [self api:@{ @"a": @"f", @"c": @1, @"r": @1 } error:&e];
    if (![f isKindOfClass:NSDictionary.class]) { [self forget]; return e; }
    for (NSDictionary *n in f[@"f"]) if ([n[@"t"] intValue] == 2) root = n[@"h"];
    for (NSDictionary *n in f[@"f"]) if ([n[@"t"] intValue] == 1 && [n[@"p"] isEqual:root] && [[self nameOf:n key:NULL] isEqualToString:kFolder]) folder = n[@"h"];
    if (root && !folder) {
        uint8_t fk[16], ek[16]; if (SecRandomCopyBytes(kSecRandomDefault, 16, fk)) { [self forget]; return AZAMegaErr(-1); }
        aza_ecb(1, _mk.bytes, fk, ek, 16);
        NSDictionary *c = [self api:@{ @"a": @"p", @"t": root, @"i": AZARequestID(),
            @"n": @[@{ @"h": @"xxxxxxxx", @"t": @1, @"a": [self attr:kFolder key:fk], @"k": AZAEnc(ek, 16) }] } error:&e];
        folder = [c isKindOfClass:NSDictionary.class] ? [c[@"f"] firstObject][@"h"] : nil;
    }
    if (!folder) { [self forget]; return e ?: AZAErr(@"No pude crear la carpeta en MEGA.", @"Couldn't create the folder in MEGA."); }
    if (!AZASetSecret(@"mega", @{ @"sid": _sid, @"mk": AZAEnc(_mk.bytes, 16), @"folder": folder, @"account": mail })) {
        [self forget]; return AZAErr(@"No pude guardar la cuenta en el llavero del iPhone.", @"Couldn't save the account in the iPhone keychain.");
    }
    AZALog(@"☁️ MEGA vinculado (cuenta v%d)", [pre[@"v"] intValue]);
    return nil;
}

- (void)linkFrom:(UIViewController *)vc done:(void (^)(NSString *))done {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"Entrar a MEGA" en:@"Sign in to MEGA"]
        message:[AZATheme t:@"Tu contraseña va directo a MEGA y no se guarda en AZAWhats." en:@"Your password goes straight to MEGA and isn't stored in AZAWhats."]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = [AZATheme t:@"Correo" en:@"Email"]; f.keyboardType = UIKeyboardTypeEmailAddress; f.textContentType = UITextContentTypeUsername;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone; f.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = [AZATheme t:@"Contraseña" en:@"Password"]; f.secureTextEntry = YES; f.textContentType = UITextContentTypePassword; }];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(@""); }]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Entrar" en:@"Sign in"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *mail = [wa.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], *pass = wa.textFields[1].text;
        if (!mail.length || !pass.length) { done([AZATheme t:@"Escribe el correo y la contraseña." en:@"Type the email and password."]); return; }
        [self enter:mail password:pass code:nil from:vc done:done];
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}
- (void)enter:(NSString *)mail password:(NSString *)pass code:(NSString *)code from:(UIViewController *)vc done:(void (^)(NSString *))done {
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:[AZATheme t:@"Entrando a MEGA…" en:@"Signing in to MEGA…"] message:nil preferredStyle:UIAlertControllerStyleAlert];
    [vc presentViewController:wait animated:YES completion:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *e = [self login:mail password:pass code:code];
        dispatch_async(dispatch_get_main_queue(), ^{ [vc dismissViewControllerAnimated:YES completion:^{
            if (e.code != -26 || ![e.domain isEqual:@"MEGA"]) { done(e.localizedDescription); return; }
            UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"Código de verificación" en:@"Verification code"]
                message:[AZATheme t:@"Escribe los 6 números de tu app de autenticación." en:@"Type the 6 digits from your authenticator app."] preferredStyle:UIAlertControllerStyleAlert];
            [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.keyboardType = UIKeyboardTypeNumberPad; f.textContentType = UITextContentTypeOneTimeCode; }];
            __weak UIAlertController *wa = a;
            [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(@""); }]];
            [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Entrar" en:@"Sign in"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [self enter:mail password:pass code:wa.textFields[0].text from:vc done:done]; }]];
            [vc presentViewController:a animated:YES completion:nil];
        }]; });
    });
}

#pragma mark Nombres y claves

- (NSString *)attr:(NSString *)name key:(const uint8_t *)key {
    NSMutableData *d = [[@"MEGA" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [d appendData:[NSJSONSerialization dataWithJSONObject:@{ @"n": name } options:0 error:nil]];
    d.length = (d.length + 15) & ~(NSUInteger)15;
    NSMutableData *o = [NSMutableData dataWithLength:d.length];
    aza_cbc0(1, key, d.bytes, o.mutableBytes, d.length);
    return AZAEnc(o.bytes, o.length);
}
- (NSString *)nameOf:(NSDictionary *)n key:(NSData **)out {
    if (![n[@"k"] isKindOfClass:NSString.class]) return nil;
    BOOL file = [n[@"t"] intValue] == 0; NSUInteger need = file ? 32 : 16;
    for (NSString *part in [n[@"k"] componentsSeparatedByString:@"/"]) {
        NSData *enc = AZADec([part componentsSeparatedByString:@":"].lastObject), *at = AZADec(n[@"a"]);
        if (enc.length != need || at.length < 16) continue;
        NSMutableData *k = [NSMutableData dataWithLength:need]; uint8_t u[24];
        aza_ecb(0, _mk.bytes, enc.bytes, k.mutableBytes, need);
        if (file) aza_mega_unkey(k.bytes, u); else memcpy(u, k.bytes, 16);
        NSMutableData *a = [NSMutableData dataWithLength:at.length & ~(NSUInteger)15];
        aza_cbc0(0, u, at.bytes, a.mutableBytes, a.length);
        if (memcmp(a.bytes, "MEGA{", 5)) continue;
        NSUInteger end = a.length; const char *c = a.bytes; while (end > 5 && c[end - 1] != '}') end--;
        id j = [NSJSONSerialization JSONObjectWithData:[a subdataWithRange:NSMakeRange(4, end - 4)] options:0 error:nil];
        if (![j isKindOfClass:NSDictionary.class] || ![j[@"n"] isKindOfClass:NSString.class]) continue;
        if (out) *out = k;
        return j[@"n"];
    }
    return nil;
}

#pragma mark Archivos

- (BOOL)ready:(NSError **)e { if ([self open]) return YES; if (e) *e = AZAErr(@"MEGA no está vinculado.", @"MEGA is not linked."); return NO; }

- (long long)freeBytes {
    NSDictionary *j = [self open] ? [self api:@{ @"a": @"uq", @"strg": @1, @"xfer": @1 } error:nil] : nil;
    return [j isKindOfClass:NSDictionary.class] && [j[@"mstrg"] isKindOfClass:NSNumber.class] ? [j[@"mstrg"] longLongValue] - [j[@"cstrg"] longLongValue] : -1;
}

// Reparte los trozos entre 4 a la vez. `one` devuelve NO si ese trozo no se pudo.
static BOOL AZAChunks(uint64_t size, BOOL (^p)(double), BOOL (^one)(size_t i, uint64_t at, size_t len), BOOL *stopped) {
    dispatch_semaphore_t slots = dispatch_semaphore_create(4); dispatch_group_t g = dispatch_group_create();
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    __block BOOL bad = NO; __block uint64_t sent = 0; NSObject *lock = [NSObject new];
    uint64_t at = 0; BOOL stop = NO;
    for (size_t i = 0; at < size && !bad && !stop; i++) {
        size_t len = (size_t)MIN((uint64_t)aza_mega_chunk_size(i), size - at); uint64_t here = at; at += len;
        dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
        dispatch_group_async(g, q, ^{ @autoreleasepool {
            BOOL ok = !bad && one(i, here, len);
            @synchronized (lock) { if (ok) sent += len; else bad = YES; }
            dispatch_semaphore_signal(slots);
        } });
        double f; @synchronized (lock) { f = (double)sent / size; }
        stop = !p(f);
    }
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    *stopped = stop;
    return !bad && !stop;
}
static size_t AZAChunkCount(uint64_t size) { size_t n = 0; for (uint64_t at = 0; at < size; n++) at += aza_mega_chunk_size(n); return n; }
static NSString *AZAHttps(NSString *u) { return [u hasPrefix:@"http://"] ? [@"https://" stringByAppendingString:[u substringFromIndex:7]] : u; }

- (NSString *)upload:(NSURL *)file name:(NSString *)name progress:(BOOL (^)(double))p error:(NSError **)e {
    if (![self ready:e]) return nil;
    uint64_t size = [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil].fileSize;
    if (!size) { if (e) *e = AZAErr(@"No pude leer el respaldo.", @"Couldn't read the backup."); return nil; }
    NSDictionary *u = [self api:@{ @"a": @"u", @"s": @(size), @"ssl": @2 } error:e];
    if (![u isKindOfClass:NSDictionary.class] || ![u[@"p"] isKindOfClass:NSString.class]) return nil;
    NSString *base = AZAHttps(u[@"p"]);
    NSMutableData *ukey = [NSMutableData dataWithLength:24], *macs = [NSMutableData dataWithLength:16 * AZAChunkCount(size)];
    int fd = open(file.fileSystemRepresentation, O_RDONLY);
    if (fd < 0 || SecRandomCopyBytes(kSecRandomDefault, 24, ukey.mutableBytes)) { if (fd >= 0) close(fd); if (e) *e = AZAErr(@"No pude leer el respaldo.", @"Couldn't read the backup."); return nil; }
    const uint8_t *uk = ukey.bytes; uint8_t *mp = macs.mutableBytes;
    __block NSString *handle = nil; __block NSError *err = nil; BOOL stopped = NO;
    BOOL ok = AZAChunks(size, p, ^BOOL(size_t i, uint64_t at, size_t len) {
        NSMutableData *d = [NSMutableData dataWithLength:len];
        if (pread(fd, d.mutableBytes, len, (off_t)at) != (ssize_t)len) return NO;
        aza_mega_chunk(uk, at, d.mutableBytes, len, mp + 16 * i);
        for (int t = 0; t < 6; t++) {
            if (t) [NSThread sleepForTimeInterval:1 << (t - 1)];
            NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/%llu", base, at]]];
            r.HTTPMethod = @"POST"; r.HTTPBody = d;
            NSHTTPURLResponse *h = nil; NSError *x = nil; NSData *o = AZAFetch(r, nil, &h, &x);
            if (o && h.statusCode == 200) {
                if (!o.length) return YES;
                NSString *s = [[NSString alloc] initWithData:o encoding:NSASCIIStringEncoding];
                if (o.length < 5 && [s hasPrefix:@"-"]) { @synchronized (self) { err = AZAMegaErr(s.integerValue); } return NO; }
                @synchronized (self) { handle = s ?: AZAEnc(o.bytes, o.length); }
                return YES;
            }
            @synchronized (self) { err = x ?: AZAErr(@"MEGA no recibió el archivo.", @"MEGA didn't receive the file."); }
        }
        return NO;
    }, &stopped);
    close(fd);
    if (!ok || !handle) { if (e) *e = stopped ? AZAStopped() : err ?: AZAErr(@"MEGA no confirmó el archivo.", @"MEGA didn't confirm the file."); return nil; }
    uint8_t k[32]; aza_mega_filekey(uk, macs.bytes, macs.length / 16, _mk.bytes, k);
    NSDictionary *f = [self api:@{ @"a": @"p", @"t": AZASecret(@"mega")[@"folder"] ?: @"", @"i": AZARequestID(),
        @"n": @[@{ @"h": handle, @"t": @0, @"a": [self attr:name key:uk], @"k": AZAEnc(k, 32) }] } error:e];
    NSString *h = [f isKindOfClass:NSDictionary.class] ? [f[@"f"] firstObject][@"h"] : nil;
    if (!h && e && !*e) *e = AZAErr(@"MEGA no guardó el archivo.", @"MEGA didn't save the file.");
    p(1);
    return h;
}

- (NSArray<NSDictionary *> *)list:(NSError **)e {
    if (![self ready:e]) return nil;
    NSString *folder = AZASecret(@"mega")[@"folder"];
    NSDictionary *f = [self api:@{ @"a": @"f", @"c": @1, @"r": @1 } error:e];
    if (![f isKindOfClass:NSDictionary.class]) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *n in f[@"f"]) {
        if ([n[@"t"] intValue] != 0 || ![n[@"p"] isEqual:folder]) continue;
        NSData *k = nil; NSString *name = [self nameOf:n key:&k];
        if (!name) continue;
        @synchronized (_keys) { _keys[n[@"h"]] = k; }
        [out addObject:@{ @"id": n[@"h"], @"name": name, @"size": n[@"s"] ?: @0, @"date": [NSDate dateWithTimeIntervalSince1970:[n[@"ts"] doubleValue]] }];
    }
    [out sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    return out;
}

- (BOOL)download:(NSString *)i to:(NSURL *)file progress:(BOOL (^)(double))p error:(NSError **)e {
    if (![self ready:e]) return NO;
    NSData *k; @synchronized (_keys) { k = _keys[i]; }
    if (!k) { if (![self list:e]) return NO; @synchronized (_keys) { k = _keys[i]; } }
    NSDictionary *g = k ? [self api:@{ @"a": @"g", @"g": @1, @"n": i, @"ssl": @2 } error:e] : nil;
    if (![g isKindOfClass:NSDictionary.class] || ![g[@"g"] isKindOfClass:NSString.class]) {
        if (e && !*e) *e = [g isKindOfClass:NSDictionary.class] && g[@"e"] ? AZAMegaErr([g[@"e"] integerValue]) : AZAErr(@"Ese respaldo ya no está en MEGA.", @"That backup is no longer in MEGA.");
        return NO;
    }
    NSString *base = AZAHttps(g[@"g"]); uint64_t size = [g[@"s"] unsignedLongLongValue];
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    int fd = open(file.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) { if (e) *e = AZAErr(@"No pude guardar el archivo en el iPhone.", @"Couldn't save the file on the iPhone."); return NO; }
    NSMutableData *ukey = [NSMutableData dataWithLength:24], *macs = [NSMutableData dataWithLength:16 * AZAChunkCount(size)];
    aza_mega_unkey(k.bytes, ukey.mutableBytes);
    const uint8_t *uk = ukey.bytes; uint8_t *mp = macs.mutableBytes; __block NSError *err = nil; BOOL stopped = NO;
    BOOL ok = AZAChunks(size, p, ^BOOL(size_t c, uint64_t at, size_t len) {
        for (int t = 0; t < 6; t++) {
            if (t) [NSThread sleepForTimeInterval:1 << (t - 1)];
            NSHTTPURLResponse *h = nil; NSError *x = nil;
            NSData *o = AZAFetch([NSURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/%llu-%llu", base, at, at + len - 1]]], nil, &h, &x);
            if (o.length == len && (h.statusCode == 200 || h.statusCode == 206)) {
                NSMutableData *d = [o mutableCopy];
                aza_mega_open(uk, at, d.mutableBytes, len, mp + 16 * c);
                return pwrite(fd, d.bytes, len, (off_t)at) == (ssize_t)len;
            }
            @synchronized (self) { err = h.statusCode == 509 ? AZAMegaErr(-17) : x ?: AZAErr(@"MEGA no entregó el archivo.", @"MEGA didn't deliver the file."); }
            if (h.statusCode == 509) return NO;
        }
        return NO;
    }, &stopped);
    ok = !close(fd) && ok;
    if (ok) {
        uint8_t mm[8]; aza_mega_mac(uk, macs.bytes, macs.length / 16, mm);
        if (memcmp(mm, (const uint8_t *)k.bytes + 24, 8)) { ok = NO; err = AZAErr(@"El archivo llegó dañado. Prueba otra vez.", @"The file arrived damaged. Try again."); }
    }
    if (!ok) { [NSFileManager.defaultManager removeItemAtURL:file error:nil]; if (e) *e = stopped ? AZAStopped() : err ?: AZAErr(@"No se pudo bajar.", @"Couldn't download."); }
    return ok;
}

- (BOOL)remove:(NSString *)i { return [self open] && [self api:@{ @"a": @"d", @"n": i, @"i": AZARequestID() } error:nil] != nil; }
@end
