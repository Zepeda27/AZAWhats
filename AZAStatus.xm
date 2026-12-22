#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "AZALog.h"
#import "AZAVersion.h"

// =====================================================================
// AZAWhats — Descarga de estados
// Botón "Guardar" en el visor de estados. Al tocarlo guarda el medio
// (foto o video) en el Carrete. Controlado por la llave "status_download".
//
// Para encontrar el medio NO adivinamos nombres internos: probamos 3 vías
//   1) escanear el objeto del estado buscando el archivo real en disco
//   2) el video que está reproduciendo (AVPlayer en pantalla)
//   3) la imagen que se está mostrando (UIImageView en pantalla)
// =====================================================================

static const NSInteger kAZASaveBtnTag = 990055;

static BOOL AZAOn(NSString *key) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:key];
}

// ---------- Toast simple ----------
static void AZAToast(UIView *host, NSString *msg) {
    if (!host) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UILabel *l = [[UILabel alloc] init];
        l.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
        UIFont *f = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        l.font = f;
        // Pintar la palomita ✓ de verde como distintivo de éxito.
        // (El color y la fuente van DENTRO del attributed string, y no se
        //  vuelve a tocar textColor después, para no borrar el verde.)
        NSMutableAttributedString *att =
            [[NSMutableAttributedString alloc] initWithString:msg];
        NSRange all = NSMakeRange(0, msg.length);
        [att addAttribute:NSFontAttributeName value:f range:all];
        [att addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:all];
        NSRange r = [msg rangeOfString:@"✓"];
        if (r.location != NSNotFound) {
            [att addAttribute:NSForegroundColorAttributeName
                        value:[UIColor systemGreenColor] range:r];
        }
        l.attributedText = att;
        l.textAlignment = NSTextAlignmentCenter;
        l.numberOfLines = 0;
        l.layer.cornerRadius = 14;
        l.clipsToBounds = YES;
        CGFloat w = MIN(host.bounds.size.width - 60, 320);
        CGSize sz = [l sizeThatFits:CGSizeMake(w - 28, 400)];
        l.frame = CGRectMake((host.bounds.size.width - (sz.width + 28)) / 2,
                             host.bounds.size.height - 150,
                             sz.width + 28, sz.height + 20);
        l.alpha = 0;
        [host addSubview:l];
        [UIView animateWithDuration:0.25 animations:^{ l.alpha = 1; } completion:^(BOOL f){
            [UIView animateWithDuration:0.35 delay:1.8 options:0 animations:^{ l.alpha = 0; }
                             completion:^(BOOL f2){ [l removeFromSuperview]; }];
        }];
    });
}

// ---------- ¿Es una ruta de medio? ----------
static BOOL AZAIsMediaPath(NSString *p) {
    if (![p isKindOfClass:[NSString class]] || p.length < 4) return NO;
    NSString *e = p.pathExtension.lowercaseString;
    static NSArray *exts = nil;
    if (!exts) exts = @[@"jpg",@"jpeg",@"png",@"webp",@"mp4",@"mov",@"m4v",@"gif",@"heic"];
    return [exts containsObject:e];
}

// ---------- (1) Escanear el grafo del objeto buscando un archivo real ----------
static NSString *AZAScan(id obj, int depth, NSMutableSet *seen, int *budget) {
    if (!obj || depth < 0 || *budget <= 0) return nil;
    (*budget)--;
    NSFileManager *fm = [NSFileManager defaultManager];

    if ([obj isKindOfClass:[NSString class]]) {
        if (AZAIsMediaPath(obj) && [fm fileExistsAtPath:obj]) return obj;
        return nil;
    }
    if ([obj isKindOfClass:[NSURL class]]) {
        NSString *p = [obj path];
        if (AZAIsMediaPath(p) && [fm fileExistsAtPath:p]) return p;
        return nil;
    }
    // No bajar por objetos de UI / datos pesados.
    if ([obj isKindOfClass:[UIResponder class]] || [obj isKindOfClass:[CALayer class]] ||
        [obj isKindOfClass:[NSData class]] || [obj isKindOfClass:[UIImage class]]) return nil;

    NSValue *k = [NSValue valueWithNonretainedObject:obj];
    if ([seen containsObject:k]) return nil;
    [seen addObject:k];

    Class c = object_getClass(obj);
    while (c && c != [NSObject class]) {
        unsigned int n = 0;
        objc_property_t *props = class_copyPropertyList(c, &n);
        for (unsigned int i = 0; i < n && *budget > 0; i++) {
            NSString *name = [NSString stringWithUTF8String:property_getName(props[i])];
            id val = nil;
            @try { val = [obj valueForKey:name]; } @catch (__unused NSException *e) { val = nil; }
            if (val) {
                NSString *found = AZAScan(val, depth - 1, seen, budget);
                if (found) { free(props); return found; }
            }
        }
        free(props);
        c = class_getSuperclass(c);
    }
    return nil;
}

// ---------- (2) Buscar un AVPlayer en el árbol de capas ----------
static AVPlayer *AZAPlayerInLayer(CALayer *layer) {
    if (!layer) return nil;
    if ([layer isKindOfClass:[AVPlayerLayer class]]) {
        AVPlayer *p = ((AVPlayerLayer *)layer).player;
        if (p) return p;
    }
    for (CALayer *s in layer.sublayers) {
        AVPlayer *p = AZAPlayerInLayer(s);
        if (p) return p;
    }
    return nil;
}

// ---------- (3) Buscar la imagen de primer plano (no el fondo borroso) ----------
static void AZACollectImageViews(UIView *v, NSMutableArray *out) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:[UIImageView class]] && ((UIImageView *)s).image) [out addObject:s];
        AZACollectImageViews(s, out);
    }
}
static UIImage *AZAForegroundImage(UIView *root) {
    NSMutableArray *ivs = [NSMutableArray array];
    AZACollectImageViews(root, ivs);
    CGFloat sw = root.bounds.size.width, sh = root.bounds.size.height;
    UIImageView *best = nil; CGFloat bestArea = 0;
    // Primero, las que NO ocupan casi toda la pantalla (evita el fondo borroso)
    for (int pass = 0; pass < 2 && !best; pass++) {
        for (UIImageView *iv in ivs) {
            CGSize sz = iv.bounds.size;
            if (sz.width < 140 || sz.height < 140) continue;
            BOOL fullscreen = (sz.width >= sw * 0.95 && sz.height >= sh * 0.95);
            if (pass == 0 && fullscreen) continue;   // 1ª vuelta: saltar fondo
            CGFloat area = sz.width * sz.height;
            if (area > bestArea) { bestArea = area; best = iv; }
        }
    }
    return best.image;
}

@interface WAStatusViewerViewController : UIViewController
- (void)azaSaveCurrentStatus;
- (void)azaAutoKeep;
@end

@interface WAViewOnceMessageViewController : UIViewController
@end

%hook WAStatusViewerViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [self azaAutoKeep];   // guardar estados vencidos (si está prendido)
    if (!AZAOn(@"status_download")) return;
    if ([self.view viewWithTag:kAZASaveBtnTag]) return;

    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = kAZASaveBtnTag;
    [b setImage:[UIImage systemImageNamed:@"arrow.down.circle.fill"] forState:UIControlStateNormal];
    b.tintColor = [UIColor whiteColor];
    b.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    b.layer.cornerRadius = 22;
    b.frame = CGRectMake(self.view.bounds.size.width - 64,
                         self.view.safeAreaInsets.top + 70, 44, 44);
    b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    [b addTarget:self action:@selector(azaSaveCurrentStatus)
        forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
}

%new
- (void)azaSaveCurrentStatus {
    NSFileManager *fm = [NSFileManager defaultManager];

    // (1) Archivo real del estado (mejor calidad: original)
    id item = nil;
    @try { item = [self valueForKey:@"currentStatusItem"]; } @catch (__unused NSException *e) {}
    if (!item) { @try { item = [self valueForKey:@"displayedStatus"]; } @catch (__unused NSException *e) {} }
    if (item) {
        int budget = 600;
        NSString *path = AZAScan(item, 4, [NSMutableSet set], &budget);
        if (path) {
            NSString *ext = path.pathExtension.lowercaseString;
            BOOL vid = [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"];
            if (vid && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
                UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, NULL);
                AZAToast(self.view, @"Video guardado en el Carrete ✓");
                return;
            } else {
                UIImage *img = [UIImage imageWithContentsOfFile:path];
                if (img) {
                    UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL);
                    AZAToast(self.view, @"Foto guardada en el Carrete ✓");
                    return;
                }
            }
        }
    }

    // (2) Video que está reproduciendo
    AVPlayer *player = AZAPlayerInLayer(self.view.layer);
    if (player && player.currentItem) {
        AVAsset *asset = player.currentItem.asset;
        if ([asset isKindOfClass:[AVURLAsset class]]) {
            NSURL *u = ((AVURLAsset *)asset).URL;
            if (u.isFileURL && [fm fileExistsAtPath:u.path] &&
                UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(u.path)) {
                UISaveVideoAtPathToSavedPhotosAlbum(u.path, nil, nil, NULL);
                AZAToast(self.view, @"Video guardado en el Carrete ✓");
                return;
            }
        }
    }

    // (3) Imagen que se está mostrando (foto de primer plano)
    UIImage *fg = AZAForegroundImage(self.view);
    if (fg) {
        UIImageWriteToSavedPhotosAlbum(fg, nil, nil, NULL);
        AZAToast(self.view, @"Foto guardada en el Carrete ✓");
        return;
    }

    AZAToast(self.view, @"No se encontró el medio del estado");
}

// --- Guardar estados vencidos: auto-guarda el estado al verlo ---
%new
- (void)azaAutoKeep {
    if (!AZAOn(@"status_keep")) return;
    static NSMutableSet *kept = nil;
    if (!kept) kept = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];

    id item = nil;
    @try { item = [self valueForKey:@"currentStatusItem"]; } @catch (__unused NSException *e) {}
    if (!item) { @try { item = [self valueForKey:@"displayedStatus"]; } @catch (__unused NSException *e) {} }

    // (1) Archivo real
    if (item) {
        int budget = 600;
        NSString *path = AZAScan(item, 4, [NSMutableSet set], &budget);
        if (path) {
            if ([kept containsObject:path]) return;
            NSString *ext = path.pathExtension.lowercaseString;
            BOOL vid = [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"];
            if (vid && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
                UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, NULL); [kept addObject:path]; return;
            }
            UIImage *img = [UIImage imageWithContentsOfFile:path];
            if (img) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL); [kept addObject:path]; return; }
        }
    }
    // (2) Video en reproducción
    AVPlayer *player = AZAPlayerInLayer(self.view.layer);
    if (player && player.currentItem && [player.currentItem.asset isKindOfClass:[AVURLAsset class]]) {
        NSURL *u = ((AVURLAsset *)player.currentItem.asset).URL;
        if (u.isFileURL && [fm fileExistsAtPath:u.path] && ![kept containsObject:u.path] &&
            UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(u.path)) {
            UISaveVideoAtPathToSavedPhotosAlbum(u.path, nil, nil, NULL); [kept addObject:u.path]; return;
        }
    }
    // (3) Imagen en pantalla (dedupe por el item mostrado)
    UIImage *fg = AZAForegroundImage(self.view);
    if (fg) {
        NSString *k = [NSString stringWithFormat:@"img-%p", item];
        if ([kept containsObject:k]) return;
        UIImageWriteToSavedPhotosAlbum(fg, nil, nil, NULL); [kept addObject:k];
    }
}

// Cuando cambia el estado mostrado (al deslizar), guardar también.
- (void)didChangeItem {
    %orig;
    [self azaAutoKeep];
}

%end

// --- Auto-guardar "ver una vez" al abrirlo (así te queda copia en Fotos) ---
static char kAZAVOMsg;     // mensaje asociado al visor
static char kAZAVOSaved;   // ya se guardó este visor

static void AZASaveViewOnce(UIViewController *vc) {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]) { AZALog(@"VO: toggle APAGADO, no guardo"); return; }
    if (objc_getAssociatedObject(vc, &kAZAVOSaved)) { AZALog(@"VO: ya guardado antes, salto"); return; }
    NSFileManager *fm = [NSFileManager defaultManager];
    #define AZA_VO_MARK() objc_setAssociatedObject(vc, &kAZAVOSaved, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC)

    // (1) Archivo real del mensaje (mejor calidad, ya descifrado al abrir)
    id msg = objc_getAssociatedObject(vc, &kAZAVOMsg);
    AZALog(@"VO guardar: msg=%@", msg ? NSStringFromClass([msg class]) : @"NIL");
    if (msg) {
        int budget = 900;
        NSString *path = AZAScan(msg, 6, [NSMutableSet set], &budget);
        AZALog(@"VO (1) scan path=%@", path ?: @"ninguno");
        if (path) {
            NSString *ext = path.pathExtension.lowercaseString;
            BOOL vid = [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"];
            if (vid && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
                UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, NULL); AZALog(@"VO ✅ guardé VIDEO del archivo"); AZA_VO_MARK(); return;
            }
            UIImage *img = [UIImage imageWithContentsOfFile:path];
            if (img) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL); AZALog(@"VO ✅ guardé FOTO del archivo"); AZA_VO_MARK(); return; }
        }
    }
    // (2) Video en reproducción
    AVPlayer *player = AZAPlayerInLayer(vc.view.layer);
    if (player && player.currentItem && [player.currentItem.asset isKindOfClass:[AVURLAsset class]]) {
        NSURL *u = ((AVURLAsset *)player.currentItem.asset).URL;
        if (u.isFileURL && [fm fileExistsAtPath:u.path] &&
            UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(u.path)) {
            UISaveVideoAtPathToSavedPhotosAlbum(u.path, nil, nil, NULL); AZALog(@"VO ✅ guardé VIDEO en reproducción"); AZA_VO_MARK(); return;
        }
    }
    // Encontrar la VENTANA visible (ahí sí está la foto, no en la vista del visor)
    UIWindow *win = vc.view.window;
    if (!win) for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (!w.hidden && w.bounds.size.height > 100) { win = w; if (w.isKeyWindow) break; }
    }
    UIView *cap = win ?: vc.view;

    // (3) Imagen en pantalla: buscar la UIImageView más grande en toda la ventana
    UIImage *fg = AZAForegroundImage(cap);
    if (fg && fg.size.width > 60 && fg.size.height > 60) {
        UIImageWriteToSavedPhotosAlbum(fg, nil, nil, NULL); AZALog(@"VO ✅ guardé imagen en pantalla (%.0fx%.0f)", fg.size.width, fg.size.height); AZA_VO_MARK(); return;
    }

    // (4) Captura de toda la VENTANA (fuerza un render para que la foto ya esté dibujada)
    CGRect b = cap.bounds;
    AZALog(@"VO (4) snapshot ventana bounds=%.0fx%.0f", b.size.width, b.size.height);
    if (b.size.width > 40 && b.size.height > 40) {
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithBounds:b];
        UIImage *snap = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [cap drawViewHierarchyInRect:b afterScreenUpdates:YES];
        }];
        if (snap) { UIImageWriteToSavedPhotosAlbum(snap, nil, nil, NULL); AZALog(@"VO ✅ guardé SNAPSHOT de ventana"); AZA_VO_MARK(); }
        else AZALog(@"VO ❌ snapshot vacío");
    } else {
        AZALog(@"VO ❌ nada que guardar");
    }
    #undef AZA_VO_MARK
}

%hook WAViewOnceMessageViewController
- (id)initWithMessage:(id)message dependencies:(id)deps userContext:(id)uc protectedViewController:(id)pvc {
    id s = %orig;
    AZALog(@"VO init(4args): message=%@", message ? NSStringFromClass([message class]) : @"NIL");
    if (s && message) objc_setAssociatedObject(s, &kAZAVOMsg, message, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return s;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    AZALog(@"VO viewDidAppear self=%@", NSStringFromClass([self class]));
    AZASaveViewOnce(self);
    // reintento por si el medio carga con un pequeño retraso
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ AZASaveViewOnce(self); });
}
%end

// ===== Cosecha de ver-una-vez: buscar el archivo descifrado recién escrito =====
// Cuando WhatsApp muestra un "ver una vez", descifra el medio a un archivo temporal.
// No adivinamos la API: escaneamos las carpetas de WhatsApp buscando archivos de
// medio modificados en los últimos segundos y guardamos el más reciente.
static NSMutableSet *gAZAVOHarvested;

static BOOL AZAIsVidType(NSString *t);

static void AZAVOTrySaveTyped(NSString *path, NSString *type, NSString *why) {
    if (![path isKindOfClass:[NSString class]]) return;
    if (!gAZAVOHarvested) gAZAVOHarvested = [NSMutableSet new];
    @synchronized (gAZAVOHarvested) {
        if ([gAZAVOHarvested containsObject:path]) return;
        [gAZAVOHarvested addObject:path];
    }
    BOOL vid = AZAIsVidType(type);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (vid) {
            // UISaveVideo necesita una ruta con extensión válida: copiamos a tmp.
            NSString *dst = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"azavo_%u.%@", arc4random(), type]];
            [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
            NSError *ce = nil;
            [[NSFileManager defaultManager] copyItemAtPath:path toPath:dst error:&ce];
            NSString *use = (!ce && [[NSFileManager defaultManager] fileExistsAtPath:dst]) ? dst : path;
            if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(use)) {
                UISaveVideoAtPathToSavedPhotosAlbum(use, nil, nil, NULL);
                AZALog(@"💾 VO %@ VIDEO %@", why, path.lastPathComponent);
            } else AZALog(@"💾 VO %@ ❌ video no compatible %@", why, path.lastPathComponent);
        } else {
            UIImage *img = [UIImage imageWithContentsOfFile:path];
            if (img) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL); AZALog(@"💾 VO %@ FOTO %@ (%.0fx%.0f)", why, path.lastPathComponent, img.size.width, img.size.height); }
            else AZALog(@"💾 VO %@ ❌ no pude leer %@", why, path.lastPathComponent);
        }
    });
}

// Clasificar por BYTES MÁGICOS (no por extensión, que WhatsApp no pone).
// Devuelve "jpg"/"png"/"gif"/"webp"/"heic"/"mp4"/"mov" o nil.
static NSString *AZASniff(NSString *path) {
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fh) return nil;
    NSData *d = [fh readDataOfLength:16];
    @try { [fh closeFile]; } @catch (__unused NSException *e) {}
    if (d.length < 12) return nil;
    const unsigned char *b = (const unsigned char *)d.bytes;
    if (b[0]==0xFF && b[1]==0xD8 && b[2]==0xFF) return @"jpg";
    if (b[0]==0x89 && b[1]==0x50 && b[2]==0x4E && b[3]==0x47) return @"png";
    if (b[0]==0x47 && b[1]==0x49 && b[2]==0x46) return @"gif";
    if (b[0]=='R'&&b[1]=='I'&&b[2]=='F'&&b[3]=='F'&&b[8]=='W'&&b[9]=='E'&&b[10]=='B'&&b[11]=='P') return @"webp";
    if (b[4]=='f'&&b[5]=='t'&&b[6]=='y'&&b[7]=='p') {
        char br[5]={(char)b[8],(char)b[9],(char)b[10],(char)b[11],0};
        NSString *brand=[NSString stringWithUTF8String:br] ?: @"";
        if ([brand hasPrefix:@"hei"]||[brand hasPrefix:@"mif"]||[brand hasPrefix:@"msf"]) return @"heic";
        if ([brand hasPrefix:@"qt"]) return @"mov";
        return @"mp4";
    }
    return nil;
}

static BOOL AZAIsVidType(NSString *t){ return [t isEqualToString:@"mp4"]||[t isEqualToString:@"mov"]; }

// Escanear buscando archivos FRESCOS reconocidos por sus bytes (sin importar el
// nombre/extensión). Solo lee los bytes de archivos de tamaño razonable.
static void AZAScanDirFresh(NSString *dir, double maxAge, NSMutableArray *out, int depth, int *budget) {
    if (depth < 0 || *budget <= 0) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:dir error:nil];
    if (!items) return;
    NSDate *now = [NSDate date];
    for (NSString *it in items) {
        if (*budget <= 0) return;
        (*budget)--;
        NSString *full = [dir stringByAppendingPathComponent:it];
        BOOL isDir = NO;
        [fm fileExistsAtPath:full isDirectory:&isDir];
        if (isDir) { AZAScanDirFresh(full, maxAge, out, depth - 1, budget); continue; }
        NSDictionary *at = [fm attributesOfItemAtPath:full error:nil];
        if (!at) continue;
        unsigned long long sz = [at[NSFileSize] unsignedLongLongValue];
        if (sz < 6000) continue;                       // muy chico para ser foto/video
        NSDate *mt = at[NSFileModificationDate];
        if (!mt) continue;
        double age = [now timeIntervalSinceDate:mt];
        if (age < -3 || age >= maxAge) continue;        // no es reciente
        NSString *type = AZASniff(full);
        if (!type) continue;                            // no es un medio reconocido
        [out addObject:@[full, @(age), type, @(sz)]];
    }
}

// ===== Cosecha EN PANTALLA: la imagen ya decodificada (no hay archivo en disco) =====
// Recorre toda la jerarquía visual buscando imágenes: UIImageView.image y
// CALayer.contents (CGImage). Registra cada una con su clase y tamaño, y guarda
// la más grande (la foto real, no íconos ni el fondo chico).
static NSMutableSet *gAZAScrSaved;

static void AZAWalkImages(UIView *v, NSMutableArray *out) {
    if (!v) return;
    if ([v isKindOfClass:[UIImageView class]]) {
        UIImage *im = ((UIImageView *)v).image;
        if (im && im.size.width >= 120 && im.size.height >= 120)
            [out addObject:@[im, NSStringFromClass([v class]), [NSValue valueWithCGSize:im.size]]];
    }
    id c = v.layer.contents;
    if (c && CFGetTypeID((__bridge CFTypeRef)c) == CGImageGetTypeID()) {
        CGImageRef cg = (__bridge CGImageRef)c;
        size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
        if (w >= 120 && h >= 120) {
            UIImage *im = [UIImage imageWithCGImage:cg];
            if (im) [out addObject:@[im, [NSStringFromClass([v class]) stringByAppendingString:@".layer"],
                                     [NSValue valueWithCGSize:CGSizeMake(w, h)]]];
        }
    }
    for (UIView *s in v.subviews) AZAWalkImages(s, out);
}

static void AZAHarvestScreen(void) {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]) return;
    NSMutableArray *imgs = [NSMutableArray array];
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.hidden || w.bounds.size.height < 100) continue;
        AZAWalkImages(w, imgs);
    }
    // ordenar por área descendente
    [imgs sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b){
        CGSize sa = [a[2] CGSizeValue], sb = [b[2] CGSizeValue];
        double aa = sa.width*sa.height, ab = sb.width*sb.height;
        return (aa > ab) ? NSOrderedAscending : (aa < ab ? NSOrderedDescending : NSOrderedSame);
    }];
    AZALog(@"🖥 pantalla: %lu imágenes", (unsigned long)imgs.count);
    int shown = 0;
    for (NSArray *c in imgs) { if (shown++ >= 8) break;
        CGSize s = [c[2] CGSizeValue];
        AZALog(@"   • %.0fx%.0f  %@", s.width, s.height, c[1]); }
    if (imgs.count) {
        UIImage *best = imgs[0][0];
        CGSize bs = [imgs[0][2] CGSizeValue];
        NSString *k = [NSString stringWithFormat:@"scr-%.0fx%.0f", bs.width, bs.height];
        if (!gAZAScrSaved) gAZAScrSaved = [NSMutableSet new];
        if (![gAZAScrSaved containsObject:k]) {
            [gAZAScrSaved addObject:k];
            UIImageWriteToSavedPhotosAlbum(best, nil, nil, NULL);
            AZALog(@"💾 VO pantalla FOTO %@ (%.0fx%.0f)", imgs[0][1], bs.width, bs.height);
        }
    }
}

static void AZAVOHarvest(void) {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]) return;
    AZAHarvestScreen();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray *roots = [NSMutableArray array];
        if (NSTemporaryDirectory()) [roots addObject:NSTemporaryDirectory()];
        NSString *home = NSHomeDirectory();
        if (home) [roots addObject:home];              // todo el contenedor de la app
        NSURL *grp = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.a73a41ae9a791446.1-5"];
        AZALog(@"🗂 grupo=%@", grp ? grp.path.lastPathComponent : @"NIL");
        if (grp) [roots addObject:grp.path];
        NSMutableArray *cands = [NSMutableArray array];
        for (NSString *r in roots) { int budget = 12000; AZAScanDirFresh(r, 40.0, cands, 6, &budget); }
        [cands sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b){ return [a[1] compare:b[1]]; }];
        AZALog(@"🗂 VO harvest: %lu candidatos frescos", (unsigned long)cands.count);
        int shown = 0;
        for (NSArray *c in cands) { if (shown++ >= 10) break;
            AZALog(@"   • %.1fs %@ %lluKB  %@", [c[1] doubleValue], c[2], [c[3] unsignedLongLongValue]/1024, c[0]); }
        if (cands.count) {
            NSArray *best = cands[0];
            AZAVOTrySaveTyped(best[0], best[2], @"harvest");
        }
    });
}

// Detector amplio: con el toggle activo, anota el nombre de CADA pantalla que
// se presenta encima (modal) o cuyo nombre sugiera "ver una vez". Así cazamos
// cómo se llama de verdad el visor.
%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]) {
        NSString *name = NSStringFromClass([self class]);
        NSString *cn = [name lowercaseString];
        BOOL kw = [cn containsString:@"once"] || [cn containsString:@"ephemeral"] ||
                  [cn containsString:@"viewonce"] || [cn containsString:@"expiring"] ||
                  [cn containsString:@"media"] || [cn containsString:@"viewer"] ||
                  [cn containsString:@"photo"] || [cn containsString:@"video"] ||
                  [cn containsString:@"image"];
        BOOL modal = (self.presentingViewController != nil);
        if (kw || (modal && [name hasPrefix:@"WA"]))
            AZALog(@"🔎 Pantalla: %@ (modal=%d)", name, modal);

        // El visor del "ver una vez" es WAMediaBrowserControllers.MediaBrowserTestViewController.
        // (El snapshot automático NO sirve: WhatsApp protege la vista. En su lugar
        //  desactivamos el bloqueo de captura en AZAViewOnce.xm para poder hacer
        //  un screenshot normal.)
        extern double gAZAVOViewerTS;
        extern int gAZAVOViewerOpen;
        if ([name containsString:@"MediaBrowser"] || [name containsString:@"ViewOnce"]) {
            gAZAVOViewerTS = CFAbsoluteTimeGetCurrent();
            gAZAVOViewerOpen = 1;
            AZALog(@"👁 Visor de medios detectado: %@ (captura ACTIVA)", name);
            // Buscar el archivo descifrado recién escrito, con reintentos.
            AZAVOHarvest();
            for (double d = 0.6; d <= 4.0; d += 1.0)
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ AZAVOHarvest(); });
            // Cerrar la ventana de captura a los 15s por si no aparece otra pantalla.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ gAZAVOViewerOpen = 0; });
        } else if ([name hasPrefix:@"WAChat"] || [name containsString:@"TabBar"] ||
                   [name containsString:@"Settings"]) {
            // Volvimos al chat/lista → el visor ya se cerró.
            gAZAVOViewerOpen = 0;
        }
    }
}
%end

// Confirmación de arranque: deja constancia de que AZAWhats cargó y el
// registro funciona (aparece apenas abrís WhatsApp).
%ctor { AZALog(@"✅ AZAWhats activo (build %d)", AZA_BUILD); }
