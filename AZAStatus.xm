#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — Descarga de estados
// Pone un botón "Guardar" en el visor de estados de WhatsApp. Al tocarlo
// toma el medio del estado que se está viendo (foto o video) y lo guarda
// en el Carrete. Controlado por la llave "status_download".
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
        l.text = msg;
        l.textColor = [UIColor whiteColor];
        l.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
        l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        l.textAlignment = NSTextAlignmentCenter;
        l.numberOfLines = 0;
        l.layer.cornerRadius = 14;
        l.clipsToBounds = YES;
        CGFloat w = MIN(host.bounds.size.width - 60, 300);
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

// ---------- Buscar la ruta del medio del estado por KVC ----------
// Probamos varios caminos conocidos hasta encontrar un archivo real.
static NSString *AZAMediaPathFrom(id obj) {
    if (!obj) return nil;
    NSArray *paths = @[
        @"message.mediaItem.mediaPath",
        @"message.mediaItem.fileURL.path",
        @"message.mediaItem.mediaURL.path",
        @"mediaItem.mediaPath",
        @"mediaItem.fileURL.path",
        @"status.message.mediaItem.mediaPath",
        @"statusInfo.message.mediaItem.mediaPath",
        @"mediaPath",
        @"fileURL.path",
        @"mediaURL.path",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *kp in paths) {
        @try {
            id v = [obj valueForKeyPath:kp];
            NSString *p = nil;
            if ([v isKindOfClass:[NSString class]]) p = v;
            else if ([v isKindOfClass:[NSURL class]]) p = [v path];
            if (p.length && [fm fileExistsAtPath:p]) return p;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

@interface WAStatusViewerViewController : UIViewController
- (void)azaSaveCurrentStatus;
@end

%hook WAStatusViewerViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!AZAOn(@"status_download")) return;
    if ([self.view viewWithTag:kAZASaveBtnTag]) return;

    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = kAZASaveBtnTag;
    UIImage *ic = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
    [b setImage:ic forState:UIControlStateNormal];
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
    id item = nil;
    @try { item = [self valueForKey:@"currentStatusItem"]; } @catch (__unused NSException *e) {}
    if (!item) { @try { item = [self valueForKey:@"displayedStatus"]; } @catch (__unused NSException *e) {} }

    NSString *path = AZAMediaPathFrom(item);
    if (!path) {
        AZAToast(self.view, @"No se encontró el medio del estado");
        return;
    }
    NSString *ext = path.pathExtension.lowercaseString;
    BOOL isVideo = [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"];

    if (isVideo) {
        if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
            UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, NULL);
            AZAToast(self.view, @"Video guardado en el Carrete ✓");
        } else {
            AZAToast(self.view, @"El video no es compatible con el Carrete");
        }
    } else {
        UIImage *img = [UIImage imageWithContentsOfFile:path];
        if (img) {
            UIImageWriteToSavedPhotosAlbum(img, nil, nil, NULL);
            AZAToast(self.view, @"Foto guardada en el Carrete ✓");
        } else {
            AZAToast(self.view, @"No se pudo leer la imagen");
        }
    }
}

%end
