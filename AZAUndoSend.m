#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AZACards.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Deshacer envío (undo_send, segundos en aza_undo_secs)
// Al tocar enviar, el texto se queda unos segundos en la barra con un letrero para arrepentirse.
// Hasta que se acaba el tiempo no sale nada del teléfono: la otra persona no recibe ni un aviso.
// No se copia ni se guarda el mensaje aparte: sigue en la caja de escribir, así que la respuesta
// citada, las menciones y la vista previa del enlace salen igual que siempre.
//   · tocar enviar otra vez: sale ya   · cambiar el texto o "Deshacer": no sale
//   · salir del chat o de WhatsApp: sale ya, para que no se quede sin enviar
// Solo textos; notas de voz, fotos y ediciones no esperan.
// (métodos revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

@interface NSObject (AZAUndoSend)
- (id)delegate;
- (id)richText;
- (id)composerView;
- (id)textView;
- (BOOL)pttRecordingIsActive;
- (BOOL)hasInterruptedPTTRecording;
- (BOOL)isPTTDraftLocked;
- (BOOL)isInMessageEditMode;
@end

static void (*oSend)(id, SEL);
static UIView *gBar;                                               // la barra que está esperando
static NSString *gText;
static CFAbsoluteTime gStart, gEnd;
static NSTimer *gTick;
static UIView *gPill;
static UILabel *gCount;
static CAShapeLayer *gRing;

static NSString *AZATextIn(id bar) {
    id r = [bar respondsToSelector:@selector(richText)] ? [bar richText] : nil;
    NSString *s = [r respondsToSelector:@selector(string)] ? [(NSAttributedString *)r string] : nil;
    return [s isKindOfClass:NSString.class] ? s : @"";
}
static UIView *AZABox(id bar) {                                    // la caja de escribir
    id c = [bar respondsToSelector:@selector(composerView)] ? [bar composerView] : nil;
    id t = [c respondsToSelector:@selector(textView)] ? [c textView] : nil;
    return [t isKindOfClass:UIView.class] ? t : nil;
}

static void AZASent(NSString *t) { [NSNotificationCenter.defaultCenter postNotificationName:@"AZAMessageSent" object:[(t ?: @"") copy]]; }
static void AZAStopWait(void) {
    [gTick invalidate]; gTick = nil;
    AZABox(gBar).alpha = 1;
    UIView *p = gPill;
    gPill = nil; gCount = nil; gRing = nil; gBar = nil; gText = nil;
    [UIView animateWithDuration:0.2 animations:^{ p.alpha = 0; p.transform = CGAffineTransformMakeScale(0.9, 0.9); } completion:^(BOOL f) { [p removeFromSuperview]; }];
}
static void AZASendNow(NSString *why) {
    id bar = gBar;
    if (!bar) return;
    NSString *t = [gText copy];
    AZAStopWait();
    AZALog(@"↩️ envío: sale (%@)", why);
    oSend(bar, @selector(send));
    AZASent(t);
}

@interface AZAUndoTap : NSObject
@end
@implementation AZAUndoTap
+ (void)undo {
    if (!gBar) return;
    AZALog(@"↩️ envío: deshecho");
    AZAStopWait();
    [[UIImpactFeedbackGenerator new] impactOccurred];
}
+ (void)tick {
    if (!gBar) return;
    CFAbsoluteTime left = gEnd - CFAbsoluteTimeGetCurrent();
    if (!gBar.window) { AZASendNow(@"se quitó la barra"); return; }
    if (![AZATextIn(gBar) isEqualToString:gText]) { AZALog(@"↩️ envío: el texto cambió, no sale"); AZAStopWait(); return; }
    if (left <= 0) { AZASendNow(@"se acabó el tiempo"); return; }
    gCount.text = [NSString stringWithFormat:@"%d", (int)ceil(left)];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    gRing.strokeEnd = left / (gEnd - gStart);
    [CATransaction commit];
}
@end

static void AZAShowPill(UIView *bar) {
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    v.layer.cornerRadius = 24; v.layer.cornerCurve = kCACornerCurveContinuous; v.clipsToBounds = YES;

    UIView *dial = [UIView new];
    gCount = [UILabel new];
    gCount.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightBold];
    gCount.textColor = UIColor.labelColor;
    gCount.textAlignment = NSTextAlignmentCenter;
    gCount.frame = CGRectMake(0, 0, 28, 28);
    [dial addSubview:gCount];
    gRing = [CAShapeLayer layer];
    gRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(14, 14) radius:12.5 startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES].CGPath;
    gRing.fillColor = UIColor.clearColor.CGColor;
    gRing.strokeColor = [AZATheme accent].CGColor;
    gRing.lineWidth = 2.5; gRing.lineCap = kCALineCapRound;
    [dial.layer addSublayer:gRing];

    UILabel *say = [UILabel new];
    say.text = T(@"Todavía no sale", @"Not sent yet");
    say.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    say.textColor = UIColor.labelColor;

    UIButton *no = [UIButton buttonWithType:UIButtonTypeSystem];
    [no setTitle:T(@"Deshacer", @"Undo") forState:UIControlStateNormal];
    [no setTitleColor:AZAInkOn([AZATheme accent]) forState:UIControlStateNormal];
    no.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    no.backgroundColor = [AZATheme accent];
    no.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
    no.layer.cornerRadius = 18;
    [no addTarget:AZAUndoTap.class action:@selector(undo) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[dial, say, no]];
    s.alignment = UIStackViewAlignmentCenter; s.spacing = 10;
    s.translatesAutoresizingMaskIntoConstraints = v.translatesAutoresizingMaskIntoConstraints = NO;
    [v.contentView addSubview:s];
    [bar.window addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [dial.widthAnchor constraintEqualToConstant:28], [dial.heightAnchor constraintEqualToConstant:28], [no.heightAnchor constraintEqualToConstant:36],
        [s.topAnchor constraintEqualToAnchor:v.contentView.topAnchor constant:6], [s.bottomAnchor constraintEqualToAnchor:v.contentView.bottomAnchor constant:-6],
        [s.leadingAnchor constraintEqualToAnchor:v.contentView.leadingAnchor constant:12], [s.trailingAnchor constraintEqualToAnchor:v.contentView.trailingAnchor constant:-6],
        [v.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor], [v.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-8],
    ]];
    v.alpha = 0; v.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ v.alpha = 1; v.transform = CGAffineTransformIdentity; } completion:nil];
    gPill = v;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, T(@"El mensaje todavía no sale. Puedes deshacerlo.", @"Not sent yet. You can undo it."));
}

static BOOL AZACanWait(id bar) {
    if (!AZAPrefOn(@"undo_send") || !NSThread.isMainThread || ![bar isKindOfClass:UIView.class] || !((UIView *)bar).window) return NO;
    #define YESTO(s) ([bar respondsToSelector:@selector(s)] && [bar s])
    if (YESTO(pttRecordingIsActive) || YESTO(hasInterruptedPTTRecording) || YESTO(isPTTDraftLocked) || YESTO(isInMessageEditMode)) return NO;
    #undef YESTO
    Class chat = objc_getClass("WAChatViewController");
    if (![bar respondsToSelector:@selector(delegate)] || !chat || ![[bar delegate] isKindOfClass:chat]) return NO;      // no en respuestas a estados ni otras barras
    return [AZATextIn(bar) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}
static void nSend(id self, SEL _cmd) {
    if (gBar == self && gBar) { AZASendNow(@"tocó otra vez"); return; }
    if (gBar) AZASendNow(@"otro chat");
    if (!AZACanWait(self)) { NSString *t = AZATextIn(self); oSend(self, _cmd); AZASent(t); return; }
    NSInteger secs = [NSUserDefaults.standardUserDefaults integerForKey:@"aza_undo_secs"];
    if (secs < 2 || secs > 30) secs = 5;
    gBar = self;
    gText = [AZATextIn(self) copy];
    gStart = CFAbsoluteTimeGetCurrent(); gEnd = gStart + secs;
    AZABox(self).alpha = 0.45;
    AZAShowPill(self);
    gTick = [NSTimer timerWithTimeInterval:0.05 target:AZAUndoTap.class selector:@selector(tick) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:gTick forMode:NSRunLoopCommonModes];
    [AZAUndoTap tick];
}

static void (*oLeave)(UIViewController *, SEL, BOOL);
static void nLeave(UIViewController *self, SEL _cmd, BOOL a) {
    if (gBar && [gBar respondsToSelector:@selector(delegate)] && [(id)gBar delegate] == self) AZASendNow(@"salió del chat");
    oLeave(self, _cmd, a);
}

__attribute__((constructor)) static void AZAUndoSendLoad(void) {
    Class bar = objc_getClass("WAChatBar"), chat = objc_getClass("WAChatViewController");
    Method s = bar ? class_getInstanceMethod(bar, @selector(send)) : NULL, l = chat ? class_getInstanceMethod(chat, @selector(viewWillDisappear:)) : NULL;
    if (!s || !l || strcmp(method_getTypeEncoding(s) ?: "", "v16@0:8") || ![bar instancesRespondToSelector:@selector(richText)]) { AZALog(@"↩️ deshacer envío: esta versión de WhatsApp es distinta"); return; }
    oLeave = (void *)method_getImplementation(l);
    if (!class_addMethod(chat, @selector(viewWillDisappear:), (IMP)nLeave, method_getTypeEncoding(l))) method_setImplementation(l, (IMP)nLeave);
    oSend = (void *)method_getImplementation(s);
    method_setImplementation(s, (IMP)nSend);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!gBar) return;
        UIApplication *app = UIApplication.sharedApplication;
        __block UIBackgroundTaskIdentifier t = [app beginBackgroundTaskWithExpirationHandler:^{ [app endBackgroundTask:t]; t = UIBackgroundTaskInvalid; }];
        AZASendNow(@"salió de WhatsApp");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (t != UIBackgroundTaskInvalid) { [app endBackgroundTask:t]; t = UIBackgroundTaskInvalid; } });
    }];
}
