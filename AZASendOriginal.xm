#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Enviar sin comprimir (send_original)
// La foto o el video se manda como DOCUMENTO, igual que si uno eligiera
// el archivo a mano: llega el original, sin tocar.
//  - Ajuste del menú = lo que viene marcado de entrada.
//  - Botón en la vista previa = cambia solo ese envío.
// No se aplica a: ver una vez, stickers, estados, canales ni a lo que se
// editó dentro de WhatsApp (el original no llevaría la edición).
// (puntos revisados en WhatsApp 26.49.75)
// =====================================================================

@interface NSObject (AZAOriginal)
// WAMultiSendMediaItem
- (NSString *)identifier;
- (NSItemProvider *)assetItemProvider;
- (NSURL *)sourceURL;
- (id)textIfPresent;
- (void)setText:(id)t;
- (BOOL)isViewOnce;
- (BOOL)isSticker;
- (BOOL)isStatus;
- (BOOL)isGroupStatus;
- (BOOL)hasFilter;
- (BOOL)hasEdits;
- (id)userContext;
- (NSUndoManager *)undoManager;
// WAMultiSendDocumentItem. Ojo: itemWithDocument:userContext: NO sirve aquí; si el archivo
// es foto o video devuelve otra vez una foto normal, y el archivo se borra antes de salir.
- (id)initWithDocument:(id)doc origin:(NSUInteger)origin userContext:(id)ctx;
// WADocumentAttachment
- (id)initWithFileURL:(NSURL *)u transferOwnership:(BOOL)own;
// Remitente y destinatarios
- (void)setAlbumCompositionDisabled:(BOOL)b;
- (BOOL)isOutgoingStatusChat;
- (id)chatJID;
- (BOOL)isNewsletterChat;
- (BOOL)isPlainStatusOnlyAudience;
// Vista previa
- (NSArray *)mediaItems;
- (UIView *)headerView;
- (BOOL)isPreviewingDocument;
- (void)showToastMessage:(NSString *)m accessibilityText:(NSString *)a;
@end

#define ASK(obj, sel) ([(obj) respondsToSelector:@selector(sel)] && [(obj) sel])
static char kMark, kBtn, kOn;

// ---------------------------------------------------------------------
// ¿Esta foto o video puede ir como original?
// ---------------------------------------------------------------------
static BOOL AZAIsMedia(id it) {
    static Class img, vid; static dispatch_once_t once;
    dispatch_once(&once, ^{ img = objc_getClass("WAMultiSendEditableImage"); vid = objc_getClass("WAMultiSendEditableVideo"); });
    return (img && [it isKindOfClass:img]) || (vid && [it isKindOfClass:vid]);
}
static BOOL AZAEdited(id it) {
    if (ASK(it, hasFilter) || ASK(it, hasEdits)) return YES;
    NSUndoManager *u = [it respondsToSelector:@selector(undoManager)] ? [it undoManager] : nil;
    return [u isKindOfClass:NSUndoManager.class] && u.canUndo;
}
static BOOL AZAEligible(id it) {
    return AZAIsMedia(it) && !ASK(it, isViewOnce) && !ASK(it, isSticker) && !ASK(it, isStatus) && !ASK(it, isGroupStatus) && !AZAEdited(it);
}

// ---------------------------------------------------------------------
// Conseguir el archivo original. done(nil) = no se pudo, mandar normal.
// ---------------------------------------------------------------------
static NSURL *AZANewPlace(NSString *name) {
    name = [(name.length ? name : @"archivo") stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
                  [@"aza-original/" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]) return nil;
    return [dir URLByAppendingPathComponent:name];
}
static NSURL *AZACopy(NSURL *from, NSString *name) {
    if (!from.isFileURL) return nil;
    if (name.length && !name.pathExtension.length && from.pathExtension.length) name = [name stringByAppendingPathExtension:from.pathExtension];
    NSURL *to = AZANewPlace(name.length ? name : from.lastPathComponent);
    return to && [NSFileManager.defaultManager copyItemAtURL:from toURL:to error:nil] ? to : nil;
}

static PHAssetResource *AZAPick(NSString *ident) {
    if (![ident isKindOfClass:NSString.class] || !ident.length) return nil;
    PHAuthorizationStatus st = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (st != PHAuthorizationStatusAuthorized && st != PHAuthorizationStatusLimited) return nil;   // no pedir permiso aquí
    PHAsset *asset = [PHAsset fetchAssetsWithLocalIdentifiers:@[ident] options:nil].firstObject;
    if (!asset) return nil;
    BOOL video = asset.mediaType == PHAssetMediaTypeVideo;
    PHAssetResource *edited = nil, *orig = nil;
    for (PHAssetResource *r in [PHAssetResource assetResourcesForAsset:asset]) {
        if (r.type == (video ? PHAssetResourceTypeFullSizeVideo : PHAssetResourceTypeFullSizePhoto)) edited = r;
        if (r.type == (video ? PHAssetResourceTypeVideo : PHAssetResourceTypePhoto)) orig = r;
    }
    return edited ?: orig;   // si la editó en Fotos, mandar como la ve en Fotos
}

static void AZAOriginalFile(id it, void (^done)(NSURL *)) {
    NSItemProvider *prov = [it respondsToSelector:@selector(assetItemProvider)] ? [it assetItemProvider] : nil;
    NSURL *src = [it respondsToSelector:@selector(sourceURL)] ? [it sourceURL] : nil;
    void (^second)(void) = ^{
        NSString *type = nil;
        if ([prov isKindOfClass:NSItemProvider.class])
            for (NSString *t in prov.registeredTypeIdentifiers)
                if (![t containsString:@"live-photo"] && ![t containsString:@"private"]) { type = t; break; }
        if (!type) { done(AZACopy(src, nil)); return; }
        [prov loadFileRepresentationForTypeIdentifier:type completionHandler:^(NSURL *u, NSError *e) {
            done((u ? AZACopy(u, prov.suggestedName) : nil) ?: AZACopy(src, nil));   // u se borra al salir de aquí
        }];
    };
    PHAssetResource *r = AZAPick([it respondsToSelector:@selector(identifier)] ? [it identifier] : nil);
    NSString *name = r.originalFilename;
    // Lo editado en Fotos se llama FullSizeRender: mejor el nombre real con su extensión
    if (r && [name hasPrefix:@"FullSizeRender"]) {
        for (PHAssetResource *o in [PHAssetResource assetResourcesForAsset:[PHAsset fetchAssetsWithLocalIdentifiers:@[r.assetLocalIdentifier] options:nil].firstObject])
            if (o.type == PHAssetResourceTypePhoto || o.type == PHAssetResourceTypeVideo)
                name = [[o.originalFilename stringByDeletingPathExtension] stringByAppendingPathExtension:name.pathExtension];
    }
    NSURL *to = r ? AZANewPlace(name) : nil;
    if (!to) { second(); return; }
    PHAssetResourceRequestOptions *o = [PHAssetResourceRequestOptions new];
    o.networkAccessAllowed = YES;    // por si el original está en iCloud
    [[PHAssetResourceManager defaultManager] writeDataForAssetResource:r toFile:to options:o completionHandler:^(NSError *e) {
        if (!e && [NSFileManager.defaultManager fileExistsAtPath:to.path]) done(to); else second();
    }];
}

// ---------------------------------------------------------------------
// Aviso "Preparando el original…" si tarda (por ejemplo, bajando de iCloud)
// ---------------------------------------------------------------------
static UIWindow *gHud = nil;
static void AZAHud(BOOL show) {
    if (!show) { gHud.hidden = YES; gHud = nil; return; }
    if (gHud) return;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class] || s.activationState != UISceneActivationStateForegroundActive) continue;
        UILabel *l = [UILabel new];
        l.text = [AZATheme t:@"Preparando el original…" en:@"Preparing the original…"];
        l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        l.textColor = UIColor.whiteColor; l.textAlignment = NSTextAlignmentCenter;
        l.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.92];
        CGSize z = ((UIWindowScene *)s).coordinateSpace.bounds.size;
        gHud = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)s];
        gHud.frame = CGRectMake((z.width - 230) / 2, 62, 230, 38);
        gHud.windowLevel = UIWindowLevelStatusBar + 1;
        gHud.userInteractionEnabled = NO;
        gHud.layer.cornerRadius = 19; gHud.clipsToBounds = YES;
        gHud.rootViewController = [UIViewController new];
        l.frame = CGRectMake(0, 0, 230, 38);
        [gHud.rootViewController.view addSubview:l];
        gHud.hidden = NO;
        return;
    }
}

// ---------------------------------------------------------------------
// Al enviar: cambiar las fotos marcadas por documentos y seguir normal
// ---------------------------------------------------------------------
static void (*gShared)(id, SEL, id) = NULL;
static Ivar gItems = NULL, gChats = NULL, gErrors = NULL;

static void AZASharedSend(id self, SEL _cmd, id completion) {
    NSArray *items = object_getIvar(self, gItems), *chats = object_getIvar(self, gChats);
    BOOL global = AZAPrefOn(@"send_original");
    NSMutableIndexSet *todo = [NSMutableIndexSet indexSet];
    if ([items isKindOfClass:NSArray.class] && [NSThread isMainThread]) {
        [items enumerateObjectsUsingBlock:^(id it, NSUInteger i, BOOL *stop) {
            NSNumber *m = objc_getAssociatedObject(it, &kMark);
            if (!(m ? m.boolValue : global) || !AZAIsMedia(it)) return;
            if (AZAEligible(it)) [todo addIndex:i];
            else AZALog(@"📄 %lu va normal (editada, ver una vez, sticker o estado)", (unsigned long)i);
        }];
    }
    BOOL ok = todo.count && [chats isKindOfClass:NSArray.class] && chats.count;
    for (id c in ok ? chats : @[]) {
        id jid = [c respondsToSelector:@selector(chatJID)] ? [c chatJID] : nil;
        if (ASK(c, isOutgoingStatusChat) || ASK(jid, isStatus) || ASK(jid, isNewsletterChat)) { ok = NO; break; }
    }
    if (!ok) { gShared(self, _cmd, completion); return; }

    id done = [completion copy];
    Class Item = objc_getClass("WAMultiSendDocumentItem"), Doc = objc_getClass("WADocumentAttachment");
    NSMutableDictionary<NSNumber *, NSURL *> *files = [NSMutableDictionary dictionary];
    dispatch_group_t g = dispatch_group_create();
    [todo enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        dispatch_group_enter(g);
        AZAOriginalFile(items[i], ^(NSURL *u) {
            @synchronized (files) { files[@(i)] = u; }
            dispatch_group_leave(g);
        });
    }];
    __block BOOL finished = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (!finished) AZAHud(YES); });
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        finished = YES; AZAHud(NO);
        NSMutableArray *out = [items mutableCopy];
        __block int n = 0;
        [todo enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
            NSURL *u = files[@(i)];
            id old = items[i];
            id doc = u ? [[Doc alloc] initWithFileURL:u transferOwnership:YES] : nil;
            // 10 = el mismo origen que usa WhatsApp al adjuntar un documento
            id neu = doc ? [[Item alloc] initWithDocument:doc origin:10 userContext:[old userContext]] : nil;
            if (![neu isKindOfClass:Item]) {         // sin original: esa se va normal
                AZALog(@"📄 %lu sin original (archivo=%d), va normal", (unsigned long)i, u != nil);
                return;
            }
            NSNumber *size = nil;
            [u getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            AZALog(@"📄 documento: .%@, %.1f MB", u.pathExtension, size.doubleValue / 1048576.0);
            id text = [old respondsToSelector:@selector(textIfPresent)] ? [old textIfPresent] : nil;
            if (text) [neu setText:text];
            out[i] = neu; n++;
        }];
        if (n) {
            object_setIvarWithStrongDefault(self, gItems, [out copy]);
            if ([self respondsToSelector:@selector(setAlbumCompositionDisabled:)]) [self setAlbumCompositionDisabled:YES];
        }
        AZALog(@"📄 sin comprimir: %d de %lu", n, (unsigned long)todo.count);
        gShared(self, _cmd, done);
        if (n && gErrors) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSArray *e = object_getIvar(self, gErrors);
            if ([e isKindOfClass:NSArray.class] && e.count) AZALog(@"📄 WhatsApp dio error al enviar: %@", e.firstObject);
        });
    });
}

// ---------------------------------------------------------------------
// Botón en la vista previa, junto a HD
// ---------------------------------------------------------------------
static void (*gPrevLayout)(id, SEL) = NULL;
static void (*gPrevSend)(id, SEL, id, id) = NULL;

static BOOL AZAPreviewOn(id vc) {
    NSNumber *n = objc_getAssociatedObject(vc, &kOn);
    return n ? n.boolValue : AZAPrefOn(@"send_original");
}
static void AZAPaint(UIButton *b, BOOL on) {
    b.tintColor = on ? UIColor.blackColor : UIColor.whiteColor;
    b.backgroundColor = on ? [AZATheme gold] : [UIColor colorWithWhite:0 alpha:0.45];
    b.accessibilityValue = on ? [AZATheme t:@"Activado" en:@"On"] : [AZATheme t:@"Desactivado" en:@"Off"];
}
static void AZAFindButtons(UIView *v, UIView *root, NSMutableArray<NSValue *> *out) {
    for (UIView *s in v.subviews) {
        if (s.hidden || s.alpha < 0.05) continue;
        if ([s isKindOfClass:UIControl.class] && s.bounds.size.width >= 20 && s.bounds.size.width <= 90)
            [out addObject:[NSValue valueWithCGRect:[s convertRect:s.bounds toView:root]]];
        else AZAFindButtons(s, root, out);
    }
}

static void AZAPreviewLayout(id self, SEL _cmd) {
    gPrevLayout(self, _cmd);
    UIViewController *vc = self;
    UIButton *b = objc_getAssociatedObject(vc, &kBtn);
    UIView *head = [self headerView];
    BOOL media = NO;
    for (id it in [self mediaItems]) if (AZAIsMedia(it) && !ASK(it, isSticker) && !ASK(it, isStatus)) { media = YES; break; }
    // Escribiendo, dibujando o recortando, WhatsApp esconde o cambia la cabecera
    if (!media || !head.window || head.hidden || head.alpha < 0.05 || ASK(self, isPreviewingDocument)) { b.hidden = YES; return; }

    if (!b) {
        b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setImage:[UIImage systemImageNamed:@"doc.badge.arrow.up" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        b.layer.cornerRadius = 18;
        b.accessibilityLabel = [AZATheme t:@"Enviar sin comprimir" en:@"Send uncompressed"];
        [b addTarget:vc action:NSSelectorFromString(@"aza_toggleOriginal") forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(vc, &kBtn, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.layer.zPosition = 50;
        [vc.view addSubview:b];
        AZAPaint(b, AZAPreviewOn(vc));
    }
    b.hidden = NO;
    // A la izquierda del primer botón de la fila (HD); si no cabe, justo debajo de la cabecera
    CGFloat W = vc.view.bounds.size.width, left = 0, first = W, midY = 0;
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    AZAFindButtons(head, vc.view, rects);
    for (NSValue *v in rects) {
        CGRect r = v.CGRectValue;
        if (CGRectGetMidX(r) < W * 0.2) left = MAX(left, CGRectGetMaxX(r));
        else if (CGRectGetMinX(r) < first) { first = CGRectGetMinX(r); midY = CGRectGetMidY(r); }
    }
    CGRect hf = [head.superview convertRect:head.frame toView:vc.view];
    CGFloat bottom = MIN(CGRectGetMaxY(hf), vc.view.safeAreaInsets.top + 70);
    CGRect f = (first < W && first - left >= 48) ? CGRectMake(first - 42, midY - 18, 36, 36)
                                                 : CGRectMake(W - 52, bottom + 8, 36, 36);
    if (!CGRectEqualToRect(b.frame, f)) b.frame = f;
}

static void AZAToggleOriginal(id self, SEL _cmd) {
    BOOL on = !AZAPreviewOn(self);
    objc_setAssociatedObject(self, &kOn, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    AZAPaint(objc_getAssociatedObject(self, &kBtn), on);
    [[UISelectionFeedbackGenerator new] selectionChanged];
    NSString *m = on ? [AZATheme t:@"Sin comprimir: llega como documento" en:@"Uncompressed: arrives as a document"]
                     : [AZATheme t:@"Envío normal" en:@"Normal send"];
    if ([self respondsToSelector:@selector(showToastMessage:accessibilityText:)]) [self showToastMessage:m accessibilityText:m];
}

static void AZAPreviewSend(id self, SEL _cmd, id items, id recipients) {
    BOOL on = AZAPreviewOn(self);
    if ([items conformsToProtocol:@protocol(NSFastEnumeration)])
        for (id it in items) objc_setAssociatedObject(it, &kMark, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gPrevSend(self, _cmd, items, recipients);
}

// ---------------------------------------------------------------------
static BOOL AZASwapO(Class c, NSString *sel, IMP repl, void **orig) {
    if (*orig) return YES;
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m) return NO;
    *orig = (void *)method_getImplementation(m);
    if (!class_addMethod(c, NSSelectorFromString(sel), repl, method_getTypeEncoding(m))) method_setImplementation(m, repl);
    return YES;
}
static BOOL AZAOriginalInstall(void) {
    Class S = objc_getClass("WAMultiSendMediaItemSender"), P = objc_getClass("WAMultiSendPreviewViewController");
    gItems = S ? class_getInstanceVariable(S, "_items") : NULL;
    gChats = S ? class_getInstanceVariable(S, "_chatSessions") : NULL;
    gErrors = S ? class_getInstanceVariable(S, "_errors") : NULL;
    BOOL parts = gItems && gChats
        && [objc_getClass("WAMultiSendDocumentItem") instancesRespondToSelector:@selector(initWithDocument:origin:userContext:)]
        && [objc_getClass("WADocumentAttachment") instancesRespondToSelector:@selector(initWithFileURL:transferOwnership:)];
    BOOL send = parts && AZASwapO(S, @"sharedSendWithCompletion:", (IMP)AZASharedSend, (void **)&gShared);
    BOOL btn = NO;
    if (send && [P instancesRespondToSelector:@selector(headerView)] && [P instancesRespondToSelector:@selector(mediaItems)]) {
        class_addMethod(P, NSSelectorFromString(@"aza_toggleOriginal"), (IMP)AZAToggleOriginal, "v@:");
        btn = AZASwapO(P, @"sendItems:recipients:", (IMP)AZAPreviewSend, (void **)&gPrevSend)
           && AZASwapO(P, @"viewDidLayoutSubviews", (IMP)AZAPreviewLayout, (void **)&gPrevLayout);
    }
    AZALog(@"📄 enviar sin comprimir: envío=%d, botón=%d", send, btn);
    return send && btn;
}
%ctor {
    if (!AZAOriginalInstall())
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil
            usingBlock:^(NSNotification *n) { AZAOriginalInstall(); }];
}
