#import "AZAIntruder.h"
#import "AZAAlerts.h"
#import "AZAVault.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>

// =====================================================================
// AZAWhats — Foto a quien falle el acceso
// Se toma un cuadro de la cámara de enfrente (sin sonido de foto) y se guarda solo en
// este teléfono. iOS siempre enseña su puntito verde mientras la cámara está prendida.
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kFolder = @"Intentos", *const kNew = @"aza_intruder_new", *const kLast = @"aza_intruder_last";
enum { kSkip = 14, kKeep = 100 };                        // cuadros para que la cámara ajuste la luz; fotos que se guardan

@interface AZASnapper : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@end
@implementation AZASnapper { dispatch_queue_t _q; AVCaptureSession *_s; int _n, _turn; BOOL _done; }
+ (instancetype)shared { static AZASnapper *x; static dispatch_once_t once; dispatch_once(&once, ^{ x = [self new]; }); return x; }
- (instancetype)init { if ((self = [super init])) _q = dispatch_queue_create("aza.intruder", DISPATCH_QUEUE_SERIAL); return self; }
- (void)go {
    dispatch_async(_q, ^{
        if (self->_s) return;
        AVCaptureDevice *cam = [AVCaptureDevice defaultDeviceWithDeviceType:AVCaptureDeviceTypeBuiltInWideAngleCamera mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionFront];
        AVCaptureDeviceInput *in = cam ? [AVCaptureDeviceInput deviceInputWithDevice:cam error:nil] : nil;
        AVCaptureVideoDataOutput *out = [AVCaptureVideoDataOutput new];
        AVCaptureSession *s = [AVCaptureSession new];
        s.automaticallyConfiguresApplicationAudioSession = NO;
        if ([s canSetSessionPreset:AVCaptureSessionPreset1280x720]) s.sessionPreset = AVCaptureSessionPreset1280x720;
        if (!in || ![s canAddInput:in] || ![s canAddOutput:out]) { AZALog(@"📸 intento: la cámara no está disponible"); return; }
        [s addInput:in]; [s addOutput:out];
        out.alwaysDiscardsLateVideoFrames = YES;
        [out setSampleBufferDelegate:self queue:self->_q];
        AVCaptureConnection *c = [out connectionWithMediaType:AVMediaTypeVideo];
        if (c.isVideoOrientationSupported) c.videoOrientation = AVCaptureVideoOrientationPortrait;
        self->_n = 0; self->_done = NO; self->_s = s;
        int turn = ++self->_turn;
        [s startRunning];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), self->_q, ^{        // otra app con la cámara: no quedarse esperando
            if (self->_s && self->_turn == turn) { AZALog(@"📸 intento: la cámara no contestó"); [self stop]; }
        });
    });
}
- (void)stop { AVCaptureSession *s = _s; _s = nil; [s stopRunning]; }
- (void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c {
    if (_done || !_s || ++_n < kSkip) return;
    _done = YES;
    CVImageBufferRef px = CMSampleBufferGetImageBuffer(b);
    CIImage *ci = px ? [CIImage imageWithCVPixelBuffer:px] : nil;
    CGImageRef cg = ci ? [[CIContext context] createCGImage:ci fromRect:ci.extent] : NULL;
    NSData *jpg = cg ? UIImageJPEGRepresentation([UIImage imageWithCGImage:cg], 0.9) : nil;
    if (cg) CGImageRelease(cg);
    dispatch_async(_q, ^{ [self stop]; });
    if (!jpg.length) return;
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *dir = [AZAVault folder:kFolder];
    NSError *e = nil;
    if (![jpg writeToFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"intento_%@.jpg", [f stringFromDate:NSDate.date]]] options:NSDataWritingAtomic error:&e]) {
        AZALog(@"📸 intento: %@", e.localizedDescription); return;
    }
    NSArray *all = [[[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'intento_'"]]
                    sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i + kKeep < all.count; i++) [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:all[i]] error:nil];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:[d integerForKey:kNew] + 1 forKey:kNew];
    [d setObject:NSDate.date forKey:kLast];
    AZALog(@"📸 intento: foto guardada");
}
@end

void AZAIntruderSnap(void) {
    if (!AZAPrefOn(@"intruder_photo")) return;
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] != AVAuthorizationStatusAuthorized) { AZALog(@"📸 intento: WhatsApp no tiene permiso de cámara"); return; }
    [[AZASnapper shared] go];
}

void AZAIntruderAsk(void (^done)(BOOL)) {
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{ done(ok); }); }];
}

UIViewController *AZAIntruderGallery(void) {
    return [AZAStatusVaultController folder:kFolder title:T(@"Intentos de entrar", @"Unlock attempts")
        none:T(@"Nadie ha intentado entrar.\n\nCuando alguien no pase el Face ID ni el código, o cancele, su foto aparece aquí con la fecha y la hora.",
               @"Nobody has tried to get in.\n\nWhen someone fails Face ID and the passcode, or cancels, their photo shows up here with the date and time.")];
}

@interface UINavigationController (AZAIntruder)
- (void)dismissAZA;                                      // Tweak.x
@end

void AZAIntruderReport(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSInteger n = [d integerForKey:kNew];
    if (n <= 0) return;
    NSDate *last = [d objectForKey:kLast];
    [d removeObjectForKey:kNew]; [d removeObjectForKey:kLast];
    NSString *ago = [last isKindOfClass:NSDate.class] ? AZASpan(-last.timeIntervalSinceNow) : nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AZAToast(@"camera.viewfinder", n == 1 ? T(@"Alguien intentó entrar", @"Someone tried to get in") : [NSString stringWithFormat:T(@"Intentaron entrar %ld veces", @"%ld attempts to get in"), (long)n],
                 ago ? [NSString stringWithFormat:T(@"Hace %@. Toca para ver la foto.", @"%@ ago. Tap to see the photo."), ago] : T(@"Toca para ver la foto.", @"Tap to see the photo."), ^{
            UIViewController *top = nil, *g = AZAIntruderGallery();
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
                if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) top = w.rootViewController;
            while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:g];
            g.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:nav action:@selector(dismissAZA)];
            [top presentViewController:nav animated:YES completion:nil];
        });
    });
}
