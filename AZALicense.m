#import "AZALicense.h"
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>

// ====== CONFIG ======
// URL de tu servidor de licencias (en tu VPS). Cambiala por la tuya.
static NSString *const kServerBase = @"https://TU-SERVIDOR-AZA.com";
// ====================

static NSString *const kActivatedKey = @"azawhats_activated";

@implementation AZALicense

+ (instancetype)shared {
    static AZALicense *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [AZALicense new]; });
    return s;
}

- (BOOL)isActivated {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kActivatedKey];
}

- (NSString *)deviceID {
    NSString *uid = [UIDevice currentDevice].identifierForVendor.UUIDString;
    return uid ?: @"desconocido";
}

- (NSString *)deviceModel {
    // Código interno (ej. iPhone14,2) -> nombre comercial aproximado.
    size_t size = 0;
    sysctlbyname("hw.machine", NULL, &size, NULL, 0);
    char *buf = malloc(size);
    sysctlbyname("hw.machine", buf, &size, NULL, 0);
    NSString *code = [NSString stringWithUTF8String:buf ?: "iPhone"];
    free(buf);

    NSDictionary *names = @{
        @"iPhone14,2": @"iPhone 13 Pro", @"iPhone14,3": @"iPhone 13 Pro Max",
        @"iPhone14,4": @"iPhone 13 mini", @"iPhone14,5": @"iPhone 13",
        @"iPhone14,7": @"iPhone 14", @"iPhone14,8": @"iPhone 14 Plus",
        @"iPhone15,2": @"iPhone 14 Pro", @"iPhone15,3": @"iPhone 14 Pro Max",
        @"iPhone15,4": @"iPhone 15", @"iPhone15,5": @"iPhone 15 Plus",
        @"iPhone16,1": @"iPhone 15 Pro", @"iPhone16,2": @"iPhone 15 Pro Max",
    };
    NSString *pretty = names[code];
    return pretty ? pretty : code; // si no está en la lista, mostramos el código
}

- (NSString *)username {
    // TODO (por versión de WhatsApp): leer el nombre de perfil real desde el
    // almacenamiento de WhatsApp. De momento, placeholder.
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"azawhats_wa_username"];
    return saved.length ? saved : @"Usuario WhatsApp";
}

- (void)checkWithServer:(void (^)(BOOL))completion {
    NSString *url = [NSString stringWithFormat:@"%@/status?device=%@", kServerBase, self.deviceID];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:url]
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            BOOL activated = self.isActivated; // si no hay red, conservamos el estado previo
            if (data && !err) {
                NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([j isKindOfClass:NSDictionary.class]) {
                    activated = [j[@"activated"] boolValue];
                    [[NSUserDefaults standardUserDefaults] setBool:activated forKey:kActivatedKey];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(activated); });
        }];
    [task resume];
}

- (void)requestActivation:(void (^)(BOOL, NSString *))completion {
    NSDictionary *body = @{
        @"device": self.deviceID,
        @"model": self.deviceModel,
        @"username": self.username,
    };
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[NSString stringWithFormat:@"%@/request", kServerBase]]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            BOOL ok = (err == nil);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(ok, ok ? @"Solicitud enviada" : @"No se pudo enviar");
            });
        }];
    [task resume];
}

@end
