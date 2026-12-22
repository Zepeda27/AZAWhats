#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — "Ver una vez" sin límite
// Hace que los mensajes de "ver una vez" se traten como normales:
// no desaparecen y se pueden ver las veces que quieras.
// Enganche: WAMessageAttachments isViewOnce -> NO (si la llave está ON).
// Llave: view_once.
// =====================================================================

static BOOL AZAVO(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]; }

// Momento (CFAbsoluteTime) en que apareció el visor de "ver una vez".
// Lo setea el detector en AZAStatus.xm. Usado para saber cuándo guardar.
double gAZAVOViewerTS = 0;
// Bandera: el visor de ver-una-vez está abierto (lo setea el detector).
int gAZAVOViewerOpen = 0;

// ¿Estamos dentro de la ventana en que el visor de ver-una-vez está activo?
static BOOL AZAVOActive(void) {
    if (!AZAVO()) return NO;
    if (gAZAVOViewerOpen) return YES;
    double dt = CFAbsoluteTimeGetCurrent() - gAZAVOViewerTS;
    return (dt >= 0 && dt < 15.0);
}

// ¿La ruta parece un medio real (y no un asset de la app)?
static BOOL AZALooksMedia(NSString *p) {
    if (![p isKindOfClass:[NSString class]] || p.length < 4) return NO;
    if ([p containsString:@".app/"]) return NO;   // asset de UI, no es medio del chat
    NSString *e = p.pathExtension.lowercaseString;
    static NSArray *x = nil;
    if (!x) x = @[@"jpg",@"jpeg",@"png",@"webp",@"mp4",@"mov",@"m4v",@"heic",@"gif"];
    return [x containsObject:e];
}

// Guardar el archivo real descifrado (foto/video) en Fotos, deduplicado.
static NSMutableSet *gAZASavedPaths;
static void AZASaveMediaFile(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    if (!gAZASavedPaths) gAZASavedPaths = [NSMutableSet new];
    @synchronized (gAZASavedPaths) {
        if ([gAZASavedPaths containsObject:path]) return;
        [gAZASavedPaths addObject:path];
    }
    NSString *ext = path.pathExtension.lowercaseString;
    BOOL vid = [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (vid && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
            UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, NULL);
            AZALog(@"💾 ver-una-vez: VIDEO guardado (%@)", path.lastPathComponent);
        } else {
            UIImage *img = [UIImage imageWithContentsOfFile:path];
            if (img) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL); AZALog(@"💾 ver-una-vez: FOTO guardada (%@)", path.lastPathComponent); }
            else AZALog(@"💾 ver-una-vez: no pude leer %@", path.lastPathComponent);
        }
    });
}

// Guardar una UIImage que ya está en memoria (cuando no hay archivo en disco).
// Deduplicado por tamaño para no guardar 10 copias del mismo medio.
static NSMutableSet *gAZASavedImgs;
static void AZASaveUIImage(UIImage *img) {
    if (![img isKindOfClass:[UIImage class]]) return;
    if (img.size.width < 100 || img.size.height < 100) return;   // ignorar íconos/thumbs
    NSString *k = [NSString stringWithFormat:@"%.0fx%.0f", img.size.width, img.size.height];
    if (!gAZASavedImgs) gAZASavedImgs = [NSMutableSet new];
    @synchronized (gAZASavedImgs) {
        if ([gAZASavedImgs containsObject:k]) return;
        [gAZASavedImgs addObject:k];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL);
        AZALog(@"💾 ver-una-vez: FOTO (memoria) guardada %.0fx%.0f", img.size.width, img.size.height);
    });
}

// ===== Swizzling por runtime para métodos de Swift (@objc) =====
// Los estados "ya abierto / vencido / fuera de ventana" del ver una vez están en
// clases Swift. Un %hook no los ve, pero sí podemos reemplazar su implementación
// en runtime: buscamos TODA clase que implemente el selector y devolvemos NO
// (cuando la llave está ON), o el valor original si está OFF.
static NSMutableDictionary<NSString *, NSValue *> *g_origBool;

static BOOL AZARetNOorOrig(id self, SEL _cmd) {
    if (AZAVO()) return NO;
    Class c = object_getClass(self);
    while (c) {
        NSString *k = [NSString stringWithFormat:@"%s::%s", class_getName(c), sel_getName(_cmd)];
        NSValue *v = g_origBool[k];
        if (v) { BOOL (*o)(id, SEL) = (BOOL (*)(id, SEL))[v pointerValue]; return o(self, _cmd); }
        c = class_getSuperclass(c);
    }
    return NO;
}

static int AZASwizzleBool(SEL sel) {
    unsigned int n = 0;
    Class *cls = objc_copyClassList(&n);
    if (!cls) return 0;
    int found = 0;
    for (unsigned int i = 0; i < n; i++) {
        Class c = cls[i];
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (!ms) continue;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) {
                const char *enc = method_getTypeEncoding(ms[j]);
                if (enc && (enc[0] == 'c' || enc[0] == 'B')) {   // devuelve BOOL
                    IMP orig = method_getImplementation(ms[j]);
                    NSString *k = [NSString stringWithFormat:@"%s::%s", class_getName(c), sel_getName(sel)];
                    g_origBool[k] = [NSValue valueWithPointer:(const void *)orig];
                    method_setImplementation(ms[j], (IMP)AZARetNOorOrig);
                    found++;
                    AZALog(@"🧩 swizzle %s en %s", sel_getName(sel), class_getName(c));
                }
                break;
            }
        }
        free(ms);
    }
    free(cls);
    return found;
}

%ctor {
    g_origBool = [NSMutableDictionary new];
    AZASwizzleBool(@selector(isViewOnceOpened));
    AZASwizzleBool(@selector(isViewOnceExpired));
    AZASwizzleBool(@selector(isPastViewOnceWindow));
}

@interface WAMessageAttachments : NSObject
@end
@interface WAMessageContainerModel : NSObject
@end
@interface XMPPConnectionMain : NSObject
@end
@interface WARemoveExpiredEphemeralMessagesTask : NSObject
@end
@interface WAMessageContextMenuActionsControl : NSObject
@end
@interface WAMediaBrowserViewController : UIViewController
@end
@interface WAGenericMediaBrowserViewController : UIViewController
@end
@interface WAMediaMessage : NSObject
- (id)mediaFilePath;
@end

%hook WAMessageAttachments
- (BOOL)isViewOnce {
    if (AZAVO()) return NO;
    return %orig;
}
// Quitar el flag DESDE EL ORIGEN: así el mensaje nunca queda como "ver una vez".
- (void)setIsViewOnce:(BOOL)v {
    if (AZAVO()) { %orig(NO); return; }
    %orig(v);
}
%end

// El modelo que maneja el chat: lo que decide si se trata como "ver una vez".
%hook WAMessageContainerModel
- (BOOL)isViewOnceMessage {
    if (AZAVO()) return NO;
    return %orig;
}
%end

// Evitar enviar el recibo de "reproducido/abierto" (técnica de Watusi:
// DISABLE_MARK_VIEW_ONCE_MEDIA_OPENED). Ojo: también afecta el aviso de
// notas de voz reproducidas mientras esté prendido.
%hook XMPPConnectionMain
- (void)sendPlayedReceiptsForMessages:(id)messages {
    if (AZAVO()) return;
    %orig;
}
%end

// Bloquear la LIMPIEZA/BORRADO del contenido "ver una vez" después de verlo,
// para que el archivo no se elimine y se pueda volver a ver.
%hook WARemoveExpiredEphemeralMessagesTask
- (void)clearSomeViewOnceContentPastItsViewingWindowInContext:(id)ctx {
    if (AZAVO()) { return; }
    %orig;
}
%end

// Permitir mostrar el contenido "ver una vez" (reabrir).
%hook WAMessageContextMenuActionsControl
- (BOOL)canShowViewOnceData {
    if (AZAVO()) return YES;
    return %orig;
}
%end

// DESACTIVAR el bloqueo de captura: cuando hacés un screenshot del "ver una vez",
// WhatsApp detecta y esconde la foto mostrando "Captura bloqueada". Si ignoramos
// ese aviso, la foto NO se esconde → el screenshot normal queda con la foto real.
%hook WAMediaBrowserViewController
- (void)userDidTakeScreenshot:(id)arg {
    if (AZAVO()) { return; }   // no esconder la foto, no avisar al remitente
    %orig;
}
%end

%hook WAGenericMediaBrowserViewController
- (void)userDidTakeScreenshot:(id)arg {
    if (AZAVO()) { return; }
    %orig;
}
- (void)verifyScreenshotProtection {
    if (AZAVO()) { return; }
    %orig;
}
%end

// Guardar el ARCHIVO REAL del "ver una vez": cuando el visor está abierto y se
// pide la ruta del medio descifrado, copiamos el archivo a Fotos.
%hook WAMediaMessage
- (id)mediaFilePath {
    id p = %orig;
    if (AZAVOActive() && [p isKindOfClass:[NSString class]]) {
        AZALog(@"📄 mediaFilePath: %@", p);
        if (AZALooksMedia((NSString *)p)) AZASaveMediaFile((NSString *)p);
    }
    return p;
}
%end

// ===== Capturar la CARGA real del archivo descifrado =====
// El visor Swift (MediaBrowserTestViewController) carga la foto/video descifrado
// desde el disco. Interceptamos esa carga mientras el visor está abierto: así
// obtenemos la ruta exacta del archivo real, sin adivinar nombres internos.

%hook UIImage
+ (UIImage *)imageWithContentsOfFile:(NSString *)path {
    if (AZAVOActive() && AZALooksMedia(path)) { AZALog(@"📄 UIImage(file): %@", path); AZASaveMediaFile(path); }
    return %orig;
}
- (id)initWithContentsOfFile:(NSString *)path {
    if (AZAVOActive() && AZALooksMedia(path)) { AZALog(@"📄 UIImage init(file): %@", path); AZASaveMediaFile(path); }
    return %orig;
}
// Si la imagen viene de memoria (NSData ya descifrado), no hay ruta: lo detectamos
// por tamaño y guardamos la imagen directamente.
+ (UIImage *)imageWithData:(NSData *)data {
    UIImage *r = %orig;
    if (AZAVOActive() && data.length > 20000 && r) { AZALog(@"🖼 UIImage(data) len=%lu", (unsigned long)data.length); AZASaveUIImage(r); }
    return r;
}
- (id)initWithData:(NSData *)data {
    id r = %orig;
    if (AZAVOActive() && data.length > 20000 && r) { AZALog(@"🖼 UIImage init(data) len=%lu", (unsigned long)data.length); AZASaveUIImage((UIImage *)r); }
    return r;
}
// WhatsApp puede decodificar a CGImage y envolverlo en UIImage para mostrarlo.
+ (UIImage *)imageWithCGImage:(CGImageRef)cg {
    UIImage *r = %orig;
    if (AZAVOActive() && r && r.size.width > 150 && r.size.height > 150) {
        AZALog(@"🖼 UIImage(CGImage) %.0fx%.0f", r.size.width, r.size.height); AZASaveUIImage(r);
    }
    return r;
}
- (id)initWithCGImage:(CGImageRef)cg {
    id r = %orig;
    if (AZAVOActive() && r && ((UIImage *)r).size.width > 150 && ((UIImage *)r).size.height > 150) {
        AZALog(@"🖼 UIImage init(CGImage) %.0fx%.0f", ((UIImage *)r).size.width, ((UIImage *)r).size.height); AZASaveUIImage((UIImage *)r);
    }
    return r;
}
%end

%hook NSData
+ (id)dataWithContentsOfFile:(NSString *)path {
    if (AZAVOActive() && AZALooksMedia(path)) { AZALog(@"📄 NSData(file): %@", path); AZASaveMediaFile(path); }
    return %orig;
}
- (id)initWithContentsOfFile:(NSString *)path {
    if (AZAVOActive() && AZALooksMedia(path)) { AZALog(@"📄 NSData init(file): %@", path); AZASaveMediaFile(path); }
    return %orig;
}
+ (id)dataWithContentsOfURL:(NSURL *)url {
    if (AZAVOActive() && url.isFileURL && AZALooksMedia(url.path)) { AZALog(@"📄 NSData(url): %@", url.path); AZASaveMediaFile(url.path); }
    return %orig;
}
- (id)initWithContentsOfURL:(NSURL *)url options:(NSUInteger)opt error:(NSError **)err {
    if (AZAVOActive() && url.isFileURL && AZALooksMedia(url.path)) { AZALog(@"📄 NSData initURL: %@", url.path); AZASaveMediaFile(url.path); }
    return %orig;
}
%end
