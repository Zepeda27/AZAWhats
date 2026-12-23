#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AZALink.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Detector de enlaces peligrosos (bad_links)
// Se usa la misma señal roja de WhatsApp ("enlace sospechoso"), que por su cuenta solo sale con
// letras disfrazadas: aquí también sale cuando el enlace se hace pasar por una marca, esconde a
// dónde va o huele a estafa. Y antes de abrirlo pregunta, diciendo por qué.
// Las reglas están en AZALink.c. Nada sale del teléfono. Los mensajes propios no se revisan.
// (métodos revisados en WhatsApp 26.49.75)
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kTrust = @"aza_link_ok";
static NSCache<NSString *, NSNumber *> *gSeen;                   // cada burbuja pregunta varias veces

static NSString *AZAFold(NSString *s) { return [s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch | NSWidthInsensitiveSearch locale:nil] ?: @""; }
static int AZARisk(NSString *url, NSString *text, NSString **host, NSString **brand) {
    char h[256], b[32];
    int r = azaLinkRisk(AZAFold(url).UTF8String ?: "", text ? AZAFold(text).UTF8String : NULL, h, b);
    if (host) *host = @(h);
    if (brand) *brand = @(b);
    return r && [[PREFS stringArrayForKey:kTrust] containsObject:@(h)] ? 0 : r;
}
static int AZARiskIn(NSString *text) {                           // el primer enlace peligroso de un mensaje
    if (text.length < 8 || [text rangeOfString:@"." options:NSLiteralSearch].location == NSNotFound) return 0;
    NSNumber *had = [gSeen objectForKey:text];
    if (had) return had.intValue;
    static NSDataDetector *find; static dispatch_once_t once;
    dispatch_once(&once, ^{ find = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil]; });
    __block int r = 0;
    [find enumerateMatchesInString:text options:0 range:NSMakeRange(0, MIN(text.length, 8000)) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        NSString *u = m.URL.absoluteString;
        if (u && (r = AZARisk(u, text, NULL, NULL))) *stop = YES;
    }];
    [gSeen setObject:@(r) forKey:text];
    return r;
}

static BOOL AZAMine(id msg) {                                    // propiedad de Core Data: puede ser BOOL o NSNumber
    SEL s = NSSelectorFromString(@"isFromMe");
    static char kind; static BOOL known;
    if (!known) {
        NSMethodSignature *g = [msg respondsToSelector:s] ? [msg methodSignatureForSelector:s] : nil;
        kind = g ? g.methodReturnType[0] : 0; known = YES;
        if (!kind) AZALog(@"🔗 enlaces: no sé de quién es el mensaje");
    }
    if (kind == '@') return [((id (*)(id, SEL))objc_msgSend)(msg, s) boolValue];
    if (kind == 'B' || kind == 'c') return ((BOOL (*)(id, SEL))objc_msgSend)(msg, s);
    return YES;
}
static long long (*oCount)(id, SEL);
static long long nCount(id self, SEL _cmd) {
    long long n = oCount(self, _cmd);
    if (n || !AZAPrefOn(@"bad_links")) return n;
    static SEL text; static BOOL can, known;
    if (!known) { text = NSSelectorFromString(@"text"); can = [self respondsToSelector:text] && [self methodSignatureForSelector:text].methodReturnType[0] == '@'; known = YES; }
    if (!can || AZAMine(self)) return n;
    NSString *t = ((id (*)(id, SEL))objc_msgSend)(self, text);
    return [t isKindOfClass:NSString.class] && AZARiskIn(t) ? 1 : 0;
}

#pragma mark - Antes de abrirlo

static NSString *AZAWhy(int r, NSString *host, NSString *brand) {
    switch (r) {
        case AZALinkBrand:   return [NSString stringWithFormat:T(@"Dice \"%@\", pero este sitio no es de %@.", @"It says \"%@\", but this site doesn't belong to %@."), brand, brand];
        case AZALinkTypo:    return [NSString stringWithFormat:T(@"Se escribe casi igual que %@ para confundirte, pero es otro sitio.", @"It's spelled almost like %@ to fool you, but it's another site."), brand];
        case AZALinkHidden:  return [NSString stringWithFormat:T(@"Esconde a dónde va: en realidad te lleva a %@.", @"It hides where it goes: it actually takes you to %@."), host];
        case AZALinkIP:      return T(@"En lugar de un nombre usa un número. Los sitios serios no hacen eso.", @"It uses a number instead of a name. Serious sites don't do that.");
        case AZALinkBait:    return T(@"Ofrece premios o pide tus datos desde un tipo de dirección muy usado en estafas.", @"It offers prizes or asks for your data from a kind of address often used in scams.");
        case AZALinkShort:   return T(@"Es un enlace acortado: no deja ver a dónde va, y el mensaje suena a estafa.", @"It's a shortened link: you can't see where it goes, and the message sounds like a scam.");
        case AZALinkProgram: return T(@"Descarga un programa. En un iPhone no sirve, y suele traer virus.", @"It downloads a program. It won't work on an iPhone and often carries malware.");
        default:             return @"";
    }
}
typedef void (*AZACheck)(id, SEL, id, BOOL, BOOL, id, id, id, id, id);
static AZACheck oCheck;
static void nCheck(id self, SEL _cmd, NSURL *url, BOOL mine, BOOL psa, id ctx, id jid, id openBad, id alert, id open) {
    NSString *host = nil, *brand = nil;
    int r = !mine && AZAPrefOn(@"bad_links") && NSThread.isMainThread && [url isKindOfClass:NSURL.class] ? AZARisk(url.absoluteString, nil, &host, &brand) : 0;
    UIViewController *top = nil;
    if (r) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) top = w.rootViewController;
        while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    }
    if (!top) { oCheck(self, _cmd, url, mine, psa, ctx, jid, openBad, alert, open); return; }
    id b1 = [openBad copy], b2 = [alert copy], b3 = [open copy];
    void (^go)(void) = ^{ oCheck(self, _cmd, url, mine, psa, ctx, jid, b1, b2, b3); };
    AZALog(@"🔗 enlace peligroso (%d): se preguntó antes de abrir", r);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"⚠️ Este enlace parece peligroso", @"⚠️ This link looks dangerous")
        message:[NSString stringWithFormat:@"%@\n\n%@", AZAWhy(r, host, brand), host] preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *no = [UIAlertAction actionWithTitle:T(@"No abrir", @"Don't open") style:UIAlertActionStyleCancel handler:nil];
    [a addAction:no];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Abrir de todos modos", @"Open anyway") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { go(); }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Confío en este sitio", @"I trust this site") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [PREFS setObject:[[PREFS stringArrayForKey:kTrust] ?: @[] arrayByAddingObject:host] forKey:kTrust];
        [gSeen removeAllObjects];
        go();
    }]];
    a.preferredAction = no;
    [top presentViewController:a animated:YES completion:nil];
}

__attribute__((constructor)) static void AZALinksLoad(void) {
    gSeen = [NSCache new]; gSeen.countLimit = 3000;
    Method c = class_getInstanceMethod(objc_getClass("WAMessage"), NSSelectorFromString(@"suspiciousLinkCount"));
    Method k = class_getInstanceMethod(objc_getClass("WAApplication"), NSSelectorFromString(@"checkURL:isFromMe:isPSAChat:userContext:messageChatJID:openSuspiciousURLHandler:alertBlock:successBlock:"));
    if (!c || strcmp(method_getTypeEncoding(c) ?: "", "q16@0:8") || !k || strcmp(method_getTypeEncoding(k) ?: "", "v72@0:8@16B24B28@32@40@?48@?56@?64")) {
        AZALog(@"🔗 enlaces: esta versión de WhatsApp es distinta"); return;
    }
    oCount = (void *)method_getImplementation(c); method_setImplementation(c, (IMP)nCount);
    oCheck = (AZACheck)method_getImplementation(k); method_setImplementation(k, (IMP)nCheck);
}
