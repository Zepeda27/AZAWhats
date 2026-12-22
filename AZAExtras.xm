#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Audios sin micrófono azul · Confirmar llamada · Limpieza
// (puntos revisados en WhatsApp 26.49.75)
// =====================================================================

@interface NSObject (AZAExtras)
- (BOOL)isPTT;
- (NSArray *)peerJIDs;
- (BOOL)video;
- (id)oneOnOneCallTransferEntryPoint;
@end

// ---------------------------------------------------------------------
// Audios sin micrófono azul (hide_audio_mic)
// Antes de avisar "reproducido", WhatsApp pregunta needsSendPlayedReceipt.
// Solo tocamos notas de voz: las fotos de "ver una vez" usan el mismo aviso.
// ---------------------------------------------------------------------
static BOOL (*gPlayedOrig)(id, SEL) = NULL;
static BOOL AZANeedsPlayed(id self, SEL _cmd) {
    if (AZAPrefOn(@"hide_audio_mic") && [self respondsToSelector:@selector(isPTT)] && [self isPTT]) return NO;
    return gPlayedOrig ? gPlayedOrig(self, _cmd) : NO;
}

// ---------------------------------------------------------------------
// Confirmar antes de llamar (confirm_call)
// Todas las llamadas que uno inicia pasan por este método de WACallManager.
// Al cancelar hacemos lo mismo que WhatsApp: completion(NO).
// ---------------------------------------------------------------------
typedef void (^AZACallDone)(BOOL started);
static void (*gCallOrig)(id, SEL, id, id, id) = NULL;
static UIWindow *gAskWindow = nil;   // ventana propia: no depende de qué pantalla esté abierta

static UIWindowScene *AZAActiveScene(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)s;
    return nil;
}

static void AZAAttemptCall(id self, SEL _cmd, id params, id failure, id completion) {
    BOOL ask = AZAPrefOn(@"confirm_call");
    // Pasar una llamada en curso de un aparato a otro no es una llamada nueva
    if (ask && [params respondsToSelector:@selector(oneOnOneCallTransferEntryPoint)]
            && [params oneOnOneCallTransferEntryPoint]) ask = NO;
    UIWindowScene *scene = (ask && [NSThread isMainThread]) ? AZAActiveScene() : nil;
    // Sin pantalla activa (Siri, Recientes del iPhone) no hay dónde preguntar: dejar pasar
    if (!ask || !scene || gAskWindow) {
        if (ask && gAskWindow) { if (completion) ((AZACallDone)completion)(NO); return; }  // doble toque
        gCallOrig(self, _cmd, params, failure, completion);
        return;
    }

    BOOL video = [params respondsToSelector:@selector(video)] && [params video];
    BOOL group = [params respondsToSelector:@selector(peerJIDs)] && [params peerJIDs].count > 1;
    NSString *title = video ? [AZATheme t:@"¿Hacer videollamada?" en:@"Start video call?"]
                            : [AZATheme t:@"¿Hacer llamada?" en:@"Start voice call?"];
    NSString *msg = group ? [AZATheme t:@"Va a sonarle a varias personas." en:@"It will ring several people."] : nil;

    id failureCopy = [failure copy], completionCopy = [completion copy];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"]
                                          style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        gAskWindow.hidden = YES; gAskWindow = nil;
        if (completionCopy) ((AZACallDone)completionCopy)(NO);
    }]];
    UIAlertAction *go = [UIAlertAction actionWithTitle:[AZATheme t:@"Llamar" en:@"Call"]
                                                 style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        gAskWindow.hidden = YES; gAskWindow = nil;
        gCallOrig(self, _cmd, params, failureCopy, completionCopy);
    }];
    [a addAction:go];
    a.preferredAction = go;

    gAskWindow = [[UIWindow alloc] initWithWindowScene:scene];
    gAskWindow.windowLevel = UIWindowLevelAlert;
    gAskWindow.rootViewController = [UIViewController new];
    gAskWindow.hidden = NO;
    [gAskWindow.rootViewController presentViewController:a animated:YES completion:nil];
}

// ---------------------------------------------------------------------
// Limpieza automática (auto_clean): una vez al día borra los temporales
// que llevan más de 3 días sin tocarse. No toca chats ni archivos guardados.
// ---------------------------------------------------------------------
static void AZAAutoClean(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (![d boolForKey:@"auto_clean"]) return;
    NSDate *last = [d objectForKey:@"aza_last_clean"];
    if ([last isKindOfClass:NSDate.class] && fabs(last.timeIntervalSinceNow) < 24 * 3600) return;
    [d setObject:[NSDate date] forKey:@"aza_last_clean"];

    NSFileManager *fm = [NSFileManager new];
    NSURL *tmp = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSArray *keys = @[NSURLIsRegularFileKey, NSURLContentModificationDateKey, NSURLFileSizeKey];
    NSDirectoryEnumerator *en = [fm enumeratorAtURL:tmp includingPropertiesForKeys:keys options:0 errorHandler:nil];
    unsigned long long bytes = 0; int count = 0;
    for (NSURL *u in en) {
        NSDictionary *v = [u resourceValuesForKeys:keys error:nil];
        NSDate *mod = v[NSURLContentModificationDateKey];
        if (![v[NSURLIsRegularFileKey] boolValue] || !mod || -mod.timeIntervalSinceNow < 3 * 24 * 3600) continue;
        if ([fm removeItemAtURL:u error:nil]) { count++; bytes += [v[NSURLFileSizeKey] unsignedLongLongValue]; }
    }
    AZALog(@"🧹 limpieza automática: %d archivos, %.1f MB", count, bytes / 1048576.0);
}

// ---------------------------------------------------------------------
static BOOL AZASwap(const char *cls, NSString *sel, IMP repl, void **orig) {
    if (*orig) return YES;
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m) return NO;
    *orig = (void *)method_getImplementation(m);
    method_setImplementation(m, repl);
    return YES;
}
static BOOL AZAExtrasInstall(void) {
    BOOL a = AZASwap("WAMessage", @"needsSendPlayedReceipt", (IMP)AZANeedsPlayed, (void **)&gPlayedOrig);
    BOOL b = AZASwap("WACallManager", @"attemptOutgoingVoiceCallWithParams:failureObserver:completion:",
                     (IMP)AZAAttemptCall, (void **)&gCallOrig);
    AZALog(@"🧩 extras: audios=%d, confirmar llamada=%d", a, b);
    return a && b;
}

%ctor {
    BOOL ready = AZAExtrasInstall();
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
        usingBlock:^(NSNotification *n) {
            if (!ready) AZAExtrasInstall();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ AZAAutoClean(); });
        }];
}
