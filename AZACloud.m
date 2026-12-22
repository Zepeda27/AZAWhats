#import "AZACloud.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <CommonCrypto/CommonCrypto.h>
#import <Security/Security.h>

// Clave pública de la app en dropbox.com/developers (no es secreta). Vacía = Dropbox "Próximamente".
static NSString *const kDropboxKey = @"";

NSError *AZAErr(NSString *es, NSString *en) {
    return [NSError errorWithDomain:@"AZARespaldo" code:1 userInfo:@{ NSLocalizedDescriptionKey: [AZATheme t:es en:en] }];
}

NSError *AZAStopped(void) { return AZAErr(@"Quedó en pausa.", @"Paused."); }

#pragma mark - Llavero

static NSMutableDictionary *AZAQuery(NSString *name) {
    return [@{ (id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"AZAWhats respaldo", (id)kSecAttrAccount: name } mutableCopy];
}
NSDictionary *AZASecret(NSString *name) {
    NSMutableDictionary *q = AZAQuery(name); q[(id)kSecReturnData] = @YES;
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((CFDictionaryRef)q, &out) != errSecSuccess) return nil;
    id j = [NSJSONSerialization JSONObjectWithData:CFBridgingRelease(out) options:0 error:nil];
    return [j isKindOfClass:NSDictionary.class] ? j : nil;
}
BOOL AZASetSecret(NSString *name, NSDictionary *value) {
    NSMutableDictionary *q = AZAQuery(name);
    SecItemDelete((CFDictionaryRef)q);
    if (!value) return YES;
    q[(id)kSecValueData] = [NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    q[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus st = SecItemAdd((CFDictionaryRef)q, NULL);
    if (st) AZALog(@"☁️ llavero: error %d", (int)st);
    return st == errSecSuccess;
}

#pragma mark - Red

NSData *AZAFetch(NSURLRequest *r, NSURL *bodyFile, NSHTTPURLResponse **resp, NSError **e) {
    static NSURLSession *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.timeoutIntervalForRequest = 90; c.timeoutIntervalForResource = 3600;
        s = [NSURLSession sessionWithConfiguration:c];
    });
    __block NSData *out = nil; __block NSError *err = nil; __block NSURLResponse *rs = nil;
    dispatch_semaphore_t w = dispatch_semaphore_create(0);
    void (^done)(NSData *, NSURLResponse *, NSError *) = ^(NSData *d, NSURLResponse *x, NSError *er) { out = d; rs = x; err = er; dispatch_semaphore_signal(w); };
    [(bodyFile ? [s uploadTaskWithRequest:r fromFile:bodyFile completionHandler:done] : [s dataTaskWithRequest:r completionHandler:done]) resume];
    dispatch_semaphore_wait(w, DISPATCH_TIME_FOREVER);
    if (resp) *resp = [rs isKindOfClass:NSHTTPURLResponse.class] ? (id)rs : nil;
    if (e) *e = err;
    return err ? nil : (out ?: NSData.data);
}

#pragma mark - Dropbox

@interface AZADropbox () <ASWebAuthenticationPresentationContextProviding>
@end
@implementation AZADropbox { ASWebAuthenticationSession *_web; NSString *_token; NSDate *_until; __weak UIWindow *_window; }
+ (instancetype)shared { static AZADropbox *x; static dispatch_once_t o; dispatch_once(&o, ^{ x = [self new]; }); return x; }
- (NSString *)name { return @"Dropbox"; }
- (BOOL)available { return kDropboxKey.length > 0; }
- (NSString *)account { return AZASecret(@"dropbox")[@"account"]; }
- (void)unlink { AZASetSecret(@"dropbox", nil); _token = nil; }
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)s { return _window; }

static NSString *AZAUrl64(NSData *d) {
    NSString *s = [d base64EncodedStringWithOptions:0];
    s = [[s stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}
static NSData *AZARandom(size_t n) {
    NSMutableData *d = [NSMutableData dataWithLength:n];
    return SecRandomCopyBytes(kSecRandomDefault, n, d.mutableBytes) ? nil : d;
}

- (NSDictionary *)form:(NSDictionary *)f error:(NSError **)e {
    NSURLComponents *c = [NSURLComponents new]; NSMutableArray *items = [NSMutableArray array];
    for (NSString *k in f) [items addObject:[NSURLQueryItem queryItemWithName:k value:f[k]]];
    c.queryItems = items;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.dropboxapi.com/oauth2/token"]];
    r.HTTPMethod = @"POST"; r.HTTPBody = [c.percentEncodedQuery dataUsingEncoding:NSUTF8StringEncoding];
    NSHTTPURLResponse *h; NSData *d = AZAFetch(r, nil, &h, e);
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if (![j isKindOfClass:NSDictionary.class] || ![j[@"access_token"] isKindOfClass:NSString.class]) {
        if (d && h.statusCode == 400 && [j[@"error"] isEqual:@"invalid_grant"]) {   // quitó el permiso desde Dropbox
            [self unlink];
            if (e) *e = AZAErr(@"Dropbox pide que vuelvas a vincular la cuenta.", @"Dropbox needs you to link the account again.");
        } else if (d && e) *e = AZAErr(@"Dropbox no aceptó la conexión.", @"Dropbox refused the connection.");
        return nil;
    }
    _token = j[@"access_token"]; _until = [NSDate dateWithTimeIntervalSinceNow:[j[@"expires_in"] doubleValue] - 300];
    return j;
}
- (NSString *)token:(NSError **)e {
    if (_token && _until.timeIntervalSinceNow > 0) return _token;
    NSString *rt = AZASecret(@"dropbox")[@"refresh"];
    if (!rt) { if (e) *e = AZAErr(@"Dropbox no está vinculado.", @"Dropbox is not linked."); return nil; }
    return [self form:@{ @"grant_type": @"refresh_token", @"refresh_token": rt, @"client_id": kDropboxKey } error:e] ? _token : nil;
}
// arg va en el cuerpo (rpc) o en la cabecera (contenido)
- (id)call:(NSString *)path arg:(id)arg body:(NSData *)body file:(NSURL *)file error:(NSError **)e {
    BOOL content = body || file;
    for (int tries = 0; ; tries++) {
        NSString *t = [self token:e]; if (!t) return nil;
        NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
            [NSString stringWithFormat:@"https://%@.dropboxapi.com/2/%@", content ? @"content" : @"api", path]]];
        r.HTTPMethod = @"POST"; r.timeoutInterval = content ? 900 : 60;
        [r setValue:[@"Bearer " stringByAppendingString:t] forHTTPHeaderField:@"Authorization"];
        NSData *a = arg ? [NSJSONSerialization dataWithJSONObject:arg options:0 error:nil] : [@"null" dataUsingEncoding:NSUTF8StringEncoding];
        if (content) {
            [r setValue:[[NSString alloc] initWithData:a encoding:NSUTF8StringEncoding] forHTTPHeaderField:@"Dropbox-API-Arg"];
            [r setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
            if (!file) r.HTTPBody = body;
        } else { [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"]; r.HTTPBody = a; }
        NSHTTPURLResponse *h; NSData *d = AZAFetch(r, file, &h, e);
        if (d && h.statusCode == 200) return [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingFragmentsAllowed error:nil] ?: @{};
        NSString *why = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
        AZALog(@"☁️ Dropbox %@: %ld %@", path, (long)h.statusCode, why.length > 160 ? [why substringToIndex:160] : why);
        if (h.statusCode == 401) _token = nil;
        else if (d && h.statusCode != 429 && h.statusCode < 500) {
            if (e) *e = [why containsString:@"insufficient_space"] ? AZAErr(@"Tu Dropbox está lleno.", @"Your Dropbox is full.")
                                                                 : AZAErr(@"Dropbox rechazó el archivo.", @"Dropbox rejected the file.");
            return nil;
        }
        if (tries >= 3) { if (e && !*e) *e = AZAErr(@"Dropbox no responde.", @"Dropbox is not responding."); return nil; }
        [NSThread sleepForTimeInterval:MIN(30, MAX(2 << tries, [h.allHeaderFields[@"Retry-After"] doubleValue]))];
    }
}

- (void)linkFrom:(UIViewController *)vc done:(void (^)(NSString *))done {
    _window = vc.view.window;
    NSString *verifier = AZAUrl64(AZARandom(48)), *state = AZAUrl64(AZARandom(12));
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; NSData *v = [verifier dataUsingEncoding:NSASCIIStringEncoding];
    CC_SHA256(v.bytes, (CC_LONG)v.length, h);
    NSString *scheme = [@"db-" stringByAppendingString:kDropboxKey], *back = [scheme stringByAppendingString:@"://2/token"];
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://www.dropbox.com/oauth2/authorize"];
    NSMutableArray *q = [NSMutableArray array];
    NSDictionary *f = @{ @"client_id": kDropboxKey, @"response_type": @"code", @"token_access_type": @"offline", @"redirect_uri": back, @"state": state,
                         @"code_challenge_method": @"S256", @"code_challenge": AZAUrl64([NSData dataWithBytes:h length:sizeof h]) };
    for (NSString *k in f) [q addObject:[NSURLQueryItem queryItemWithName:k value:f[k]]];
    c.queryItems = q;
    _web = [[ASWebAuthenticationSession alloc] initWithURL:c.URL callbackURLScheme:scheme completionHandler:^(NSURL *u, NSError *err) {
        NSMutableDictionary *got = [NSMutableDictionary dictionary];
        for (NSURLQueryItem *i in [NSURLComponents componentsWithURL:u ?: [NSURL URLWithString:@"x:"] resolvingAgainstBaseURL:NO].queryItems) got[i.name] = i.value;
        if (![got[@"state"] isEqual:state] || !got[@"code"]) { dispatch_async(dispatch_get_main_queue(), ^{ done(@""); }); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *e = nil;
            NSDictionary *j = [self form:@{ @"grant_type": @"authorization_code", @"code": got[@"code"], @"client_id": kDropboxKey,
                                            @"redirect_uri": back, @"code_verifier": verifier } error:&e];
            NSString *fail = e.localizedDescription;
            if (j[@"refresh_token"]) {
                NSDictionary *me = [self call:@"users/get_current_account" arg:nil body:nil file:nil error:nil];
                NSString *mail = [me[@"email"] isKindOfClass:NSString.class] ? me[@"email"] : @"Dropbox";
                if (!AZASetSecret(@"dropbox", @{ @"refresh": j[@"refresh_token"], @"account": mail }))
                    fail = [AZATheme t:@"No pude guardar la cuenta en el llavero del iPhone." en:@"Couldn't save the account in the iPhone keychain."];
            } else if (!fail) fail = [AZATheme t:@"Dropbox no aceptó la conexión." en:@"Dropbox refused the connection."];
            dispatch_async(dispatch_get_main_queue(), ^{ done(fail); });
        });
    }];
    _web.presentationContextProvider = self;
    if (![_web start]) done([AZATheme t:@"No pude abrir Dropbox." en:@"Couldn't open Dropbox."]);
}

- (long long)freeBytes {
    NSDictionary *j = [self call:@"users/get_space_usage" arg:nil body:nil file:nil error:nil];
    NSDictionary *a = [j isKindOfClass:NSDictionary.class] ? j[@"allocation"] : nil;
    return [a[@"allocated"] isKindOfClass:NSNumber.class] ? [a[@"allocated"] longLongValue] - [j[@"used"] longLongValue] : -1;
}

- (NSString *)upload:(NSURL *)file name:(NSString *)name progress:(BOOL (^)(double))p error:(NSError **)e {
    unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil].fileSize;
    NSDictionary *commit = @{ @"path": [@"/" stringByAppendingString:name], @"mode": @"overwrite", @"mute": @YES };
    if (size <= 8 << 20) {
        NSDictionary *j = [self call:@"files/upload" arg:commit body:nil file:file error:e];
        p(1); return j ? commit[@"path"] : nil;
    }
    NSFileHandle *in = [NSFileHandle fileHandleForReadingFromURL:file error:e]; if (!in) return nil;
    NSString *sid = [self call:@"files/upload_session/start" arg:@{ @"close": @NO } body:NSData.data file:nil error:e][@"session_id"];
    unsigned long long at = 0;
    while (sid && at < size) @autoreleasepool {
        NSError *re = nil;
        NSData *d = [in readDataUpToLength:8 << 20 error:&re];
        if (!d.length) { if (e) *e = re ?: AZAErr(@"No pude leer el respaldo.", @"Couldn't read the backup."); sid = nil; break; }
        NSError *ue = nil;
        if (![self call:@"files/upload_session/append_v2" arg:@{ @"cursor": @{ @"session_id": sid, @"offset": @(at) }, @"close": @NO } body:d file:nil error:&ue]) {
            if (e) *e = ue; sid = nil; break;
        }
        at += d.length;
        if (!p((double)at / size)) { if (e) *e = AZAStopped(); sid = nil; }
    }
    [in closeAndReturnError:nil];
    if (!sid) return nil;
    return [self call:@"files/upload_session/finish" arg:@{ @"cursor": @{ @"session_id": sid, @"offset": @(size) }, @"commit": commit }
                 body:NSData.data file:nil error:e] ? commit[@"path"] : nil;
}
- (NSArray<NSDictionary *> *)list:(NSError **)e {
    NSMutableArray *out = [NSMutableArray array];
    NSDictionary *j = [self call:@"files/list_folder" arg:@{ @"path": @"", @"limit": @1000 } body:nil file:nil error:e];
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    while (j) {
        for (NSDictionary *f in j[@"entries"]) if ([f[@".tag"] isEqual:@"file"])
            [out addObject:@{ @"id": f[@"path_lower"] ?: f[@"id"], @"name": f[@"name"], @"size": f[@"size"] ?: @0,
                              @"date": [iso dateFromString:f[@"server_modified"] ?: @""] ?: NSDate.distantPast }];
        if (![j[@"has_more"] boolValue]) break;
        j = [self call:@"files/list_folder/continue" arg:@{ @"cursor": j[@"cursor"] } body:nil file:nil error:e];
    }
    if (!j) return nil;
    [out sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    return out;
}
- (BOOL)download:(NSString *)i to:(NSURL *)file progress:(BOOL (^)(double))p error:(NSError **)e {
    NSString *t = [self token:e]; if (!t) return NO;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://content.dropboxapi.com/2/files/download"]];
    r.HTTPMethod = @"POST";
    [r setValue:[@"Bearer " stringByAppendingString:t] forHTTPHeaderField:@"Authorization"];
    NSData *a = [NSJSONSerialization dataWithJSONObject:@{ @"path": i } options:0 error:nil];
    [r setValue:[[NSString alloc] initWithData:a encoding:NSUTF8StringEncoding] forHTTPHeaderField:@"Dropbox-API-Arg"];
    __block BOOL ok = NO; __block NSError *err = nil;
    dispatch_semaphore_t w = dispatch_semaphore_create(0);
    NSURLSessionDownloadTask *task = [NSURLSession.sharedSession downloadTaskWithRequest:r completionHandler:^(NSURL *u, NSURLResponse *rs, NSError *er) {
        err = er;
        if (u && ((NSHTTPURLResponse *)rs).statusCode == 200) {
            NSError *x = nil; [NSFileManager.defaultManager removeItemAtURL:file error:nil];
            ok = [NSFileManager.defaultManager moveItemAtURL:u toURL:file error:&x]; if (x) err = x;
        }
        dispatch_semaphore_signal(w);
    }];
    [task resume];
    BOOL stop = NO;
    while (dispatch_semaphore_wait(w, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2)))
        if (!stop && !p(task.countOfBytesExpectedToReceive > 0 ? (double)task.countOfBytesReceived / task.countOfBytesExpectedToReceive : 0)) { stop = YES; [task cancel]; }
    if (!ok && e) *e = stop ? AZAStopped() : err ?: AZAErr(@"Dropbox no entregó el archivo.", @"Dropbox didn't deliver the file.");
    return ok;
}
- (BOOL)remove:(NSString *)i { return [self call:@"files/delete_v2" arg:@{ @"path": i } body:nil file:nil error:nil] != nil; }
@end
