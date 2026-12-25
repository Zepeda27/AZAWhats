#import "AZASaveProfilePhoto.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Guardar foto de perfil
// En el visor de foto de perfil a pantalla completa (WAPictureContainerViewControllerV3)
// se agrega un botón "Guardar foto". Toma la imagen que se está mostrando (el UIImageView
// más grande; si no, una captura de la vista) y la guarda en la galería.
// =====================================================================

static NSString *ST(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

static UIViewController *TopVC(void) {
    UIWindow *key = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { key = w; break; }
        if (key) break;
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

// La imagen (UIImageView) más grande del árbol de vistas.
static UIImage *BestImage(UIView *v, CGFloat *bestArea) {
    UIImage *best = nil;
    if ([v isKindOfClass:UIImageView.class]) {
        UIImage *im = ((UIImageView *)v).image;
        if (im) { CGFloat a = im.size.width * im.size.height; if (a > *bestArea) { *bestArea = a; best = im; } }
    }
    for (UIView *sv in v.subviews) { UIImage *im = BestImage(sv, bestArea); if (im) best = im; }
    return best;
}
static UIImage *SnapshotView(UIView *v) {
    if (!v || v.bounds.size.width < 2 || v.bounds.size.height < 2) return nil;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:v.bounds.size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [v drawViewHierarchyInRect:v.bounds afterScreenUpdates:NO]; }];
}

@interface AZASaveTarget : NSObject
+ (instancetype)shared;
- (void)save:(UIButton *)sender;
@end
@implementation AZASaveTarget
+ (instancetype)shared { static AZASaveTarget *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [AZASaveTarget new]; }); return s; }
- (void)toast:(NSString *)msg {
    UIViewController *vc = TopVC(); if (!vc) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [vc presentViewController:a animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [a dismissViewControllerAnimated:YES completion:nil]; });
    }];
}
- (void)save:(UIButton *)sender {
    @try {
        UIViewController *vc = objc_getAssociatedObject(sender, "azavc");
        if (!vc) return;
        CGFloat area = 0;
        UIImage *img = BestImage(vc.view, &area);
        if (!img || area < 10000) {   // sin UIImageView util -> captura de la vista de la foto
            UIView *pv = nil; @try { pv = [vc valueForKey:@"profilePictureView"]; } @catch (__unused NSException *e) {}
            UIImage *snap = SnapshotView(pv ?: vc.view);
            if (snap) img = snap;
        }
        if (!img) { [self toast:ST(@"No pude obtener la foto", @"Couldn't get the photo")]; return; }
        UIImageWriteToSavedPhotosAlbum(img, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
    } @catch (__unused NSException *e) {}
}
- (void)image:(UIImage *)img didFinishSavingWithError:(NSError *)e contextInfo:(void *)ci {
    [self toast:(e ? ST(@"No se pudo guardar (revisa el permiso de Fotos)", @"Couldn't save (check Photos permission)") : ST(@"Foto guardada ✓", @"Photo saved ✓"))];
}
@end

static void (*gVDAorig)(id, SEL, BOOL);
static void gVDAhook(id self, SEL _cmd, BOOL animated) {
    gVDAorig(self, _cmd, animated);
    @try {
        UIViewController *vc = self;
        if (objc_getAssociatedObject(vc.view, "azasavebtn")) return;
        objc_setAssociatedObject(vc.view, "azasavebtn", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImage *icon = [UIImage systemImageNamed:@"square.and.arrow.down"];
        [b setImage:icon forState:UIControlStateNormal];
        [b setTitle:[@"  " stringByAppendingString:ST(@"Guardar foto", @"Save photo")] forState:UIControlStateNormal];
        b.tintColor = UIColor.whiteColor;
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        b.layer.cornerRadius = 22;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 20);
        b.translatesAutoresizingMaskIntoConstraints = NO;
        objc_setAssociatedObject(b, "azavc", vc, OBJC_ASSOCIATION_ASSIGN);
        [b addTarget:[AZASaveTarget shared] action:@selector(save:) forControlEvents:UIControlEventTouchUpInside];
        [vc.view addSubview:b];
        [NSLayoutConstraint activateConstraints:@[
            [b.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
            [b.bottomAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.bottomAnchor constant:-28],
            [b.heightAnchor constraintEqualToConstant:44],
        ]];
    } @catch (__unused NSException *e) {}
}

__attribute__((constructor)) static void AZASavePhotoLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    for (NSString *cn in @[@"WAPictureContainerViewControllerV3", @"WAPictureContainerViewController"]) {
        Class c = objc_getClass(cn.UTF8String);
        if (!c) continue;
        SEL sel = @selector(viewDidAppear:);
        Method m = class_getInstanceMethod(c, sel);
        if (!m) continue;
        gVDAorig = (void (*)(id, SEL, BOOL))method_getImplementation(m);
        // class_addMethod solo afecta a ESTA clase (si el método venía heredado, no toca al padre).
        if (!class_addMethod(c, sel, (IMP)gVDAhook, method_getTypeEncoding(m)))
            method_setImplementation(m, (IMP)gVDAhook);
        AZALog(@"💾 guardar foto de perfil: listo (%@)", cn);
        break;
    }
}
