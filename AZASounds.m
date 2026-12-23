#import "AZASounds.h"
#import "AZATone.h"
#import "AZAVault.h"
#import "AZACards.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Sonidos (sounds)
// WhatsApp toca un sonido al enviar y al recibir dentro de un chat
// (WAMessageNotificationCenter). Aquí se cambia por otro o se calla. Lo que decide
// SI suena sigue siendo WhatsApp: su opción de sonidos, el modo silencio, etc.
// Los tonos de las notificaciones no se tocan: esos los pone iOS.
// (revisado en WhatsApp 26.49.75)
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kOut = @"aza_sound_out", *const kIn = @"aza_sound_in";
// Valor guardado: nil = el de WhatsApp, "none" = nada, "tone:3" = uno de AZAWhats, "file:nombre.wav" = tuyo

static NSArray<NSString *> *AZAToneNames(void) {
    return @[T(@"Gota", @"Drop"), T(@"Burbuja", @"Bubble"), T(@"Campanita", @"Bell"), T(@"Cristal", @"Glass"), T(@"Madera", @"Wood"), T(@"Dúo", @"Duo"), T(@"Arpa", @"Harp"), T(@"Susurro", @"Whoosh")];
}
static BOOL AZAWriteWav(NSString *path, const short *pcm, int n, int rate) {
    #pragma pack(push, 1)
    struct { char riff[4]; uint32_t size; char wave[8]; uint32_t len; uint16_t fmt, ch; uint32_t rate, bps; uint16_t align, bits; char data[4]; uint32_t bytes; } h =
        { {'R','I','F','F'}, 36 + n * 2, {'W','A','V','E','f','m','t',' '}, 16, 1, 1, rate, rate * 2, 2, 16, {'d','a','t','a'}, n * 2 };
    #pragma pack(pop)
    NSMutableData *d = [NSMutableData dataWithBytes:&h length:sizeof h];
    [d appendBytes:pcm length:n * 2];
    return [d writeToFile:path atomically:YES];
}
static NSString *AZASoundPath(NSString *value) {
    NSString *dir = [AZAVault folder:@"Sonidos"];
    if ([value hasPrefix:@"file:"]) return [dir stringByAppendingPathComponent:[value substringFromIndex:5].lastPathComponent];
    if (![value hasPrefix:@"tone:"]) return nil;
    int k = [value substringFromIndex:5].intValue;
    NSString *p = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".tono-1-%d.wav", k]];
    if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
    int max = AZA_RATE * 2, n;
    short *pcm = malloc(max * sizeof(short));
    n = pcm ? aza_tone(k, pcm, max) : 0;
    BOOL ok = n > 0 && AZAWriteWav(p, pcm, n, AZA_RATE);
    free(pcm);
    return ok ? p : nil;
}
static NSString *AZASoundName(NSString *value) {
    if (!value.length) return T(@"El de WhatsApp", @"WhatsApp's");
    if ([value isEqual:@"none"]) return T(@"Sin sonido", @"No sound");
    if ([value hasPrefix:@"file:"]) return [value substringFromIndex:5].stringByDeletingPathExtension;
    NSUInteger k = (NSUInteger)[value substringFromIndex:MIN(value.length, (NSUInteger)5)].intValue;
    return k < AZAToneNames().count ? AZAToneNames()[k] : T(@"El de WhatsApp", @"WhatsApp's");
}
// YES = ya se atendió (sonó el nuestro o tocaba silencio)
static BOOL AZAPlay(NSString *value) {                          // en el hilo principal
    if (!value.length) return NO;
    if ([value isEqual:@"none"]) return YES;
    static NSMutableDictionary<NSString *, NSNumber *> *ids;
    if (!ids) ids = [NSMutableDictionary dictionary];
    NSString *p = AZASoundPath(value);
    if (!p || ![NSFileManager.defaultManager fileExistsAtPath:p]) return NO;
    NSNumber *have = ids[p];
    if (!have) {
        SystemSoundID s = 0;
        if (AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:p], &s) != kAudioServicesNoError) return NO;
        have = ids[p] = @(s);
    }
    AudioServicesPlaySystemSound((SystemSoundID)have.unsignedIntValue);
    return YES;
}

#pragma mark - Ganchos

static void (*oOut)(id, SEL), (*oIn)(id, SEL), (*oShort)(id, SEL);
static void AZAInstead(NSString *key, id me, SEL s, void (*orig)(id, SEL)) {
    NSString *v = [PREFS stringForKey:key];
    if (!v.length) { orig(me, s); return; }
    if (NSThread.isMainThread) { if (!AZAPlay(v)) orig(me, s); return; }
    dispatch_async(dispatch_get_main_queue(), ^{ if (!AZAPlay(v)) orig(me, s); });
}
static void nOut(id me, SEL s)   { AZAInstead(kOut, me, s, oOut); }
static void nIn(id me, SEL s)    { AZAInstead(kIn, me, s, oIn); }
static void nShort(id me, SEL s) { AZAInstead(kIn, me, s, oShort); }

__attribute__((constructor)) static void AZASoundsLoad(void) {
    Class c = objc_getClass("WAMessageNotificationCenter");
    struct { const char *sel; void *to; void **old; } h[] = {
        { "playOutgoingSoundEffect", (void *)nOut, (void **)&oOut },
        { "playIncomingSoundEffect", (void *)nIn, (void **)&oIn },
        { "playIncomingSoundEffectShort", (void *)nShort, (void **)&oShort },
    };
    int n = 0;
    for (int i = 0; c && i < 3; i++) {
        Method m = class_getInstanceMethod(c, sel_registerName(h[i].sel));
        if (!m || strcmp(method_getTypeEncoding(m) ?: "", "v16@0:8")) continue;
        *h[i].old = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)h[i].to);
        n++;
    }
    AZALog(@"🧩 sonidos: %d de 3", n);
}

#pragma mark - Pantalla

@interface AZASoundsController () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end
@implementation AZASoundsController {
    UITableView *_table;
    BOOL _incoming;                                             // cuál de los dos se está eligiendo
    NSArray<NSString *> *_values;                               // "" = el de WhatsApp
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Sonidos", @"Sounds");
    _table = AZACardTable(self, 20);
    [self load];
}
- (void)load {
    NSMutableArray *v = [NSMutableArray arrayWithObjects:@"", @"none", nil];
    for (int i = 0; i < AZA_TONES; i++) [v addObject:[NSString stringWithFormat:@"tone:%d", i]];
    for (NSString *f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:[AZAVault folder:@"Sonidos"] error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)])
        if (![f hasPrefix:@"."]) [v addObject:[@"file:" stringByAppendingString:f]];
    _values = v;
    [_table reloadData];
}
- (NSString *)key { return _incoming ? kIn : kOut; }
- (NSString *)now { return [PREFS stringForKey:[self key]] ?: @""; }
- (void)side:(UISegmentedControl *)s { _incoming = s.selectedSegmentIndex == 1; [_table reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 1 ? _values.count : 1; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:@[T(@"Al enviar", @"Sending"), T(@"Al recibir", @"Receiving")]];
        s.selectedSegmentIndex = _incoming;
        [s addTarget:self action:@selector(side:) forControlEvents:UIControlEventValueChanged];
        UIStackView *v = AZAStack(UILayoutConstraintAxisVertical, 12, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[AZAText(T(@"Dentro de los chats", @"Inside chats"), 17, UIFontWeightBold, UIColor.labelColor),
            AZAText(T(@"Toca uno para oírlo y ponerlo. Suena solo si en WhatsApp tienes prendidos los sonidos de conversaciones. El tono de las notificaciones no cambia.",
                      @"Tap one to hear it and set it. It plays only if conversation sounds are on in WhatsApp. Notification tones don't change."), 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]), s]);
        return AZACard(v, 14);
    }
    if (ip.section == 2) {
        UITableViewCell *c = AZACardRow(@"plus.circle", [AZATheme accent], T(@"Agregar un audio mío", @"Add my own audio"), UIColor.labelColor, nil, T(@"Desde Archivos; se usan los primeros 5 segundos", @"From Files; the first 5 seconds are used"), @[AZAArrow()]);
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    NSString *v = _values[ip.row];
    BOOL on = [v isEqual:[self now]];
    UIImageView *check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:on ? @"checkmark.circle.fill" : @"circle" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightRegular]]];
    check.tintColor = on ? [AZATheme accent] : UIColor.tertiaryLabelColor;
    AZAKeep(check);
    UITableViewCell *c = AZACardRow(!v.length ? @"message" : [v isEqual:@"none"] ? @"speaker.slash" : [v hasPrefix:@"file:"] ? @"music.note" : @"waveform",
        UIColor.labelColor, AZASoundName(v), UIColor.labelColor, nil, nil, @[check]);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 2) {
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:YES];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    } else if (ip.section == 1) {
        NSString *v = _values[ip.row];
        if (v.length) [PREFS setObject:v forKey:[self key]]; else [PREFS removeObjectForKey:[self key]];
        AZAPlay(v);
        [t reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
    }
}
// Los que agregó la persona se borran deslizando
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || ![_values[ip.row] hasPrefix:@"file:"]) return nil;
    NSString *v = _values[ip.row];
    return [UISwipeActionsConfiguration configurationWithActions:@[[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:T(@"Borrar", @"Delete")
        handler:^(UIContextualAction *a, UIView *s, void (^done)(BOOL)) {
            [NSFileManager.defaultManager removeItemAtPath:AZASoundPath(v) error:nil];
            for (NSString *k in @[kOut, kIn]) if ([[PREFS stringForKey:k] isEqual:v]) [PREFS removeObjectForKey:k];
            done(YES);
            [self load];
        }]]];
}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    NSError *e = nil;
    AVAudioFile *f = [[AVAudioFile alloc] initForReading:u commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&e];
    double rate = f.processingFormat.sampleRate;
    AVAudioFrameCount n = (AVAudioFrameCount)MIN((double)f.length, rate * 5);
    AVAudioPCMBuffer *b = f && n && rate >= 8000 ? [[AVAudioPCMBuffer alloc] initWithPCMFormat:f.processingFormat frameCapacity:n] : nil;
    BOOL ok = b && [f readIntoBuffer:b frameCount:n error:&e] && b.frameLength;
    if (ok) {
        n = b.frameLength;
        AVAudioChannelCount ch = b.format.channelCount;
        NSMutableData *pcm = [NSMutableData dataWithLength:n * 2];
        short *o = pcm.mutableBytes;
        AVAudioFrameCount fade = MIN(n / 2, (AVAudioFrameCount)(rate * 0.03));       // que no termine de golpe
        for (AVAudioFrameCount i = 0; i < n; i++) {
            float s = 0;
            for (AVAudioChannelCount k = 0; k < ch; k++) s += b.floatChannelData[k][i] / ch;
            if (n - i <= fade) s *= (float)(n - i) / fade;
            o[i] = (short)(MAX(-1, MIN(1, s)) * 32767);
        }
        NSString *name = [[u.lastPathComponent.stringByDeletingPathExtension stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
        while ([name hasPrefix:@"."]) name = [name substringFromIndex:1];
        if (!name.length) name = T(@"Mi sonido", @"My sound");
        NSString *base = name, *dir = [AZAVault folder:@"Sonidos"];
        for (int k = 2; [NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".wav"]]]; k++) name = [NSString stringWithFormat:@"%@ %d", base, k];
        ok = AZAWriteWav([dir stringByAppendingPathComponent:[name stringByAppendingString:@".wav"]], o, (int)n, (int)rate);
        if (ok) {
            NSString *v = [NSString stringWithFormat:@"file:%@.wav", name];
            [PREFS setObject:v forKey:[self key]];
            [self load];
            AZAPlay(v);
        }
    }
    if (ok) return;
    AZALog(@"🎵 sonido propio: %@", e.localizedDescription ?: @"no se pudo leer");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:T(@"Ese audio no se pudo leer. Prueba con un .m4a, .mp3 o .wav.", @"That audio couldn't be read. Try an .m4a, .mp3 or .wav.") preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    });
}
@end
