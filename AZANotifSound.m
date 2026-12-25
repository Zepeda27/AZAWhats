#import "AZANotifSound.h"
#import "AZATheme.h"
#import "AZALog.h"
#import "AZAFocus.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

// =====================================================================
// AZAWhats — Tono de notificación propio (notif_tone)
// Deja al usuario poner su propio sonido de notificación. El archivo (WAV PCM, ≤30s)
// se escribe en el Library/Sounds del contenedor de la app, que es donde el sistema
// busca el sonido por nombre al presentar la notificación. El ajuste (encendido +
// nombre) se guarda en el App Group del perfil, que la extensión de notificaciones lee.
// Para que suene con la app CERRADA hace falta el dylib de la extensión (build de prueba).
// =====================================================================

// SPI de Security para leer el App Group del perfil firmado (igual que en la extensión)
typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

NSString *AZANotifGroupId(void) {
    static NSString *cached = nil; static dispatch_once_t once;
    dispatch_once(&once, ^{
        SecTaskRef t = SecTaskCreateFromSelf(NULL);
        if (!t) return;
        CFTypeRef v = SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.security.application-groups"), NULL);
        if (v) {
            if ([(__bridge id)v isKindOfClass:NSArray.class] && [(__bridge NSArray *)v count]) {
                // ordenar para que app y extensión elijan SIEMPRE el mismo grupo
                NSArray *groups = [(__bridge NSArray *)v sortedArrayUsingSelector:@selector(compare:)];
                cached = groups.firstObject;
            }
            CFRelease(v);
        }
        CFRelease(t);
    });
    return cached;
}
static NSUserDefaults *GDEF(void) {
    NSString *g = AZANotifGroupId();
    return g ? [[NSUserDefaults alloc] initWithSuiteName:g] : NSUserDefaults.standardUserDefaults;
}
static NSString *const kToneFile = @"aza_tone.wav";
static NSString *SoundsDir(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [base stringByAppendingPathComponent:@"Sounds"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static NSString *TonePath(void) { return [SoundsDir() stringByAppendingPathComponent:kToneFile]; }
// Carpeta compartida (App Group) donde la extensión de notificaciones puede alcanzar el tono
static NSString *GroupToneDir(void) {
    NSString *gid = AZANotifGroupId();
    if (!gid) return nil;
    NSURL *c = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:gid];
    if (!c) return nil;
    NSString *d = [c.path stringByAppendingPathComponent:@"AZATones"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

// Escribe un WAV PCM 16-bit (little-endian; arm64 ya es LE)
static BOOL WriteWav(NSString *path, const int16_t *samples, uint32_t frames, uint32_t rate, uint16_t ch) {
    if (!samples || !frames) return NO;
    uint32_t dataBytes = frames * ch * 2;
    NSMutableData *d = [NSMutableData data];
    uint32_t u; uint16_t h;
    [d appendBytes:"RIFF" length:4]; u = 36 + dataBytes; [d appendBytes:&u length:4];
    [d appendBytes:"WAVE" length:4];
    [d appendBytes:"fmt " length:4]; u = 16; [d appendBytes:&u length:4];
    h = 1; [d appendBytes:&h length:2];                 // PCM
    h = ch; [d appendBytes:&h length:2];
    u = rate; [d appendBytes:&u length:4];
    u = rate * ch * 2; [d appendBytes:&u length:4];      // byte rate
    h = ch * 2; [d appendBytes:&h length:2];             // block align
    h = 16; [d appendBytes:&h length:2];                 // bits
    [d appendBytes:"data" length:4]; u = dataBytes; [d appendBytes:&u length:4];
    [d appendBytes:samples length:dataBytes];
    return [d writeToFile:path atomically:YES];
}

// Marca el tono como activo en el App Group (lo que lee la extensión)
static void ActivateTone(BOOL on) {
    NSUserDefaults *g = GDEF();
    [g setBool:on forKey:@"notif_tone_on"];
    [g setObject:kToneFile forKey:@"notif_tone_file"];
    if (on) {                                            // copiar al grupo para que la extensión lo alcance
        NSString *gd = GroupToneDir();
        if (gd) {
            NSString *dst = [gd stringByAppendingPathComponent:kToneFile];
            [NSFileManager.defaultManager removeItemAtPath:dst error:nil];
            [NSFileManager.defaultManager copyItemAtPath:TonePath() toPath:dst error:nil];
        }
    }
}
static BOOL ToneOn(void) { return [GDEF() boolForKey:@"notif_tone_on"]; }
static BOOL ToneExists(void) { return [NSFileManager.defaultManager fileExistsAtPath:TonePath()]; }

// Tono de ejemplo: un repique corto de dos notas (para probar el mecanismo end-to-end)
static BOOL MakeDemoTone(void) {
    uint32_t rate = 44100; double dur = 0.75; uint32_t n = (uint32_t)(rate * dur);
    int16_t *s = (int16_t *)malloc(n * sizeof(int16_t));
    if (!s) return NO;
    double fade = 0.015 * rate;
    for (uint32_t i = 0; i < n; i++) {
        double t = (double)i / rate;
        double f = (t < 0.33) ? 880.0 : 1174.7;                       // La5 -> Re6
        double env = 1.0;
        if (i < fade) env = i / fade;
        else if (n - i < fade) env = (n - i) / fade;
        env *= exp(-2.2 * t);
        double v = sin(2.0 * M_PI * f * t) * env;
        s[i] = (int16_t)(v * 22000.0);
    }
    BOOL ok = WriteWav(TonePath(), s, n, rate, 1);
    free(s);
    return ok;
}

// Copia el archivo elegido a un temporal local, bajándolo de iCloud si hace falta
static NSURL *LocalCopy(NSURL *url) {
    NSString *ext = url.pathExtension.length ? url.pathExtension : @"audio";
    NSURL *tmp = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"aza_src." stringByAppendingString:ext]]];
    [NSFileManager.defaultManager removeItemAtURL:tmp error:nil];
    NSFileCoordinator *coord = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    __block BOOL ok = NO;
    __block NSError *ce = nil;
    void (^read)(void) = ^{ [coord coordinateReadingItemAtURL:url options:0 error:&ce byAccessor:^(NSURL *u) {
        ok = [NSFileManager.defaultManager copyItemAtURL:u toURL:tmp error:nil];
    }]; };
    read();
    if (!ok) {                                           // estaba en iCloud sin bajar: pedir descarga y reintentar
        [NSFileManager.defaultManager startDownloadingUbiquitousItemAtURL:url error:nil];
        for (int i = 0; i < 24 && !ok; i++) { [NSThread sleepForTimeInterval:0.25]; read(); }
    }
    return ok ? tmp : nil;
}

// Convierte un audio cualquiera (mp3/m4a/wav/caf…) a WAV mono ≤30s en Library/Sounds
static BOOL ImportTone(NSURL *url, NSString **err) {
    NSError *e = nil;
    BOOL sec = [url startAccessingSecurityScopedResource];
    NSURL *local = LocalCopy(url);
    if (sec) [url stopAccessingSecurityScopedResource];
    if (!local) { if (err) *err = T(@"No pude abrir el archivo (¿está en iCloud sin bajar? tócalo en Archivos para descargarlo).", @"Couldn't open the file (is it in iCloud? tap it in Files to download it)."); return NO; }
    AVAudioFile *f = [[AVAudioFile alloc] initForReading:local error:&e];
    if (!f) { [NSFileManager.defaultManager removeItemAtURL:local error:nil]; if (err) *err = T(@"No pude leer ese audio.", @"Couldn't read that audio."); return NO; }
    AVAudioFormat *pf = f.processingFormat;
    uint32_t rate = (uint32_t)pf.sampleRate; uint16_t chIn = (uint16_t)pf.channelCount;
    AVAudioFrameCount total = (AVAudioFrameCount)f.length;
    AVAudioFrameCount cap = (AVAudioFrameCount)MIN((double)total, pf.sampleRate * 30.0);
    if (cap == 0) { [NSFileManager.defaultManager removeItemAtURL:local error:nil]; if (err) *err = T(@"Ese audio está vacío.", @"That audio is empty."); return NO; }
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:pf frameCapacity:cap];
    BOOL okread = [f readIntoBuffer:buf frameCount:cap error:&e];
    f = nil;
    [NSFileManager.defaultManager removeItemAtURL:local error:nil];
    if (!okread || buf.frameLength == 0 || !buf.floatChannelData) { if (err) *err = T(@"No pude convertir ese audio.", @"Couldn't convert that audio."); return NO; }

    uint32_t fr = buf.frameLength;
    int16_t *s = (int16_t *)malloc(fr * sizeof(int16_t));
    if (!s) { if (err) *err = T(@"Sin memoria.", @"Out of memory."); return NO; }
    float *const *ch = buf.floatChannelData;
    // Pase 1: buscar el pico (mezclado a mono) para normalizar el volumen.
    double peak = 0;
    for (uint32_t i = 0; i < fr; i++) {
        double acc = 0;
        for (uint16_t c = 0; c < chIn; c++) acc += ch[c][i];
        acc /= MAX(1, chIn);
        double a = acc < 0 ? -acc : acc;
        if (a > peak) peak = a;
    }
    // Normalizar al 97% de la escala. Si venía muy bajito, sube hasta 20x; si venía fuerte, baja para no saturar.
    double gain = (peak > 1e-4) ? (0.97 / peak) : 1.0;
    if (gain > 20.0) gain = 20.0;
    // Pase 2: escribir con la ganancia aplicada.
    for (uint32_t i = 0; i < fr; i++) {
        double acc = 0;
        for (uint16_t c = 0; c < chIn; c++) acc += ch[c][i];
        acc /= MAX(1, chIn);
        acc *= gain;
        if (acc > 1) acc = 1; else if (acc < -1) acc = -1;
        s[i] = (int16_t)(acc * 32767.0);
    }
    BOOL ok = WriteWav(TonePath(), s, fr, rate, 1);
    free(s);
    if (!ok && err) *err = T(@"No pude guardar el tono.", @"Couldn't save the tone.");
    return ok;
}

// --- Gancho en la APP ---
// Cuando llega un mensaje con WhatsApp vivo (primer plano o los ~20s de fondo), la propia app
// programa la notificación aquí mismo (no la extensión). Le cambiamos el sonido al tono elegido.
static NSString *AppActiveTone(void) {
    NSUserDefaults *g = GDEF();
    if (![g boolForKey:@"notif_tone_on"]) return nil;
    NSString *n = [g stringForKey:@"notif_tone_file"];
    return (n.length && ToneExists()) ? n : nil;
}
static void (*oAddReq)(id, SEL, UNNotificationRequest *, void (^)(NSError *));
static void nAddReq(id self, SEL _cmd, UNNotificationRequest *req, void (^h)(NSError *)) {
    // Modo concentración: oculta el aviso si el chat no está permitido (nunca a los recordatorios).
    if ([req isKindOfClass:UNNotificationRequest.class] && [req.content isKindOfClass:UNNotificationContent.class]
        && ![req.identifier hasPrefix:@"aza_rem_"]
        && AZAFocusShouldSuppress(req.content.threadIdentifier, req.content.title)) {
        if (h) h(nil);
        return;
    }
    NSString *tone = AppActiveTone();
    if ([req.identifier hasPrefix:@"aza_rem_"]) tone = nil;   // los recordatorios conservan su propio sonido
    if (tone && [req isKindOfClass:UNNotificationRequest.class] && [req.content isKindOfClass:UNNotificationContent.class]) {
        @try {
            UNMutableNotificationContent *mc = [req.content mutableCopy];
            if (mc) {
                mc.sound = [UNNotificationSound soundNamed:tone];
                UNNotificationRequest *nr = [UNNotificationRequest requestWithIdentifier:req.identifier content:mc trigger:req.trigger];
                static dispatch_once_t once; dispatch_once(&once, ^{ AZALog(@"🔔 tono: cambié el sonido de un aviso de la app (%@)", tone); });
                oAddReq(self, _cmd, nr, h);
                return;
            }
        } @catch (__unused NSException *e) {}
    }
    oAddReq(self, _cmd, req, h);
}

// Diagnóstico al arrancar + instalar el gancho de avisos de la app
__attribute__((constructor))
static void AZANotifDiag(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    NSUserDefaults *g = GDEF();
    double at = [g doubleForKey:@"notif_tone_nse_at"];
    AZALog(@"🔔 tono: grupo=%@ on=%d archivo=%@ existe=%d extensión=%@ @%.0f",
           AZANotifGroupId() ?: @"(ninguno)", (int)[g boolForKey:@"notif_tone_on"],
           [g stringForKey:@"notif_tone_file"] ?: @"-", (int)ToneExists(),
           [g stringForKey:@"notif_tone_nse_status"] ?: @"-", at);

    Class unc = objc_getClass("UNUserNotificationCenter");
    SEL s = @selector(addNotificationRequest:withCompletionHandler:);
    Method m = unc ? class_getInstanceMethod(unc, s) : NULL;
    if (m) {
        oAddReq = (void (*)(id, SEL, UNNotificationRequest *, void (^)(NSError *)))method_getImplementation(m);
        if (!class_addMethod(unc, s, (IMP)nAddReq, method_getTypeEncoding(m) ?: "v32@0:8@16@?24"))
            method_setImplementation(m, (IMP)nAddReq);
        AZALog(@"🔔 tono: gancho de avisos de la app puesto");
    } else AZALog(@"🔔 tono: no encontré UNUserNotificationCenter");
}

#pragma mark - Pantalla

@interface AZANotifSoundController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) AVAudioPlayer *player;
@end

@implementation AZANotifSoundController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Tono de notificación", @"Notification tone");
    [AZATheme styleTable:self.tableView];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? T(@"Tu tono", @"Your tone") : T(@"Activar", @"Enable");
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s != 1) return nil;
    NSUserDefaults *g = GDEF();
    NSString *grp = AZANotifGroupId() ?: T(@"(ninguno en el perfil)", @"(none in profile)");
    NSString *st = [g stringForKey:@"notif_tone_nse_status"];
    double at = [g doubleForKey:@"notif_tone_nse_at"];
    NSString *last = at > 0 ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:at] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle] : @"—";
    return [NSString stringWithFormat:T(@"Suena también con WhatsApp cerrado (hace falta el build de prueba).\nGrupo: %@\nExtensión: %@ · %@",
                                        @"Also plays with WhatsApp closed (needs the test build).\nGroup: %@\nExtension: %@ · %@"),
            grp, st ?: @"—", last];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card];
    c.textLabel.textColor = UIColor.labelColor;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0) {
        NSString *title, *sym;
        if (ip.row == 0) { title = T(@"Usar tono de ejemplo", @"Use sample tone"); sym = @"bell.badge"; c.detailTextLabel.text = T(@"Un repique corto para probar", @"A short chime to test"); }
        else if (ip.row == 1) { title = T(@"Elegir mi tono (archivo)", @"Choose my tone (file)"); sym = @"folder"; c.detailTextLabel.text = T(@"Audio ≤30s; lo convierto", @"Audio ≤30s; I'll convert it"); }
        else { title = T(@"Escuchar", @"Play"); sym = @"play.circle"; c.detailTextLabel.text = ToneExists() ? nil : T(@"Primero elige un tono", @"Pick a tone first"); }
        c.textLabel.text = title;
        c.imageView.image = [UIImage systemImageNamed:sym];
        c.imageView.tintColor = [AZATheme accent];
        c.accessoryType = ip.row == 2 ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    } else {
        c.textLabel.text = T(@"Usar mi tono", @"Use my tone");
        c.imageView.image = [UIImage systemImageNamed:@"speaker.wave.3"];
        c.imageView.tintColor = [AZATheme accent];
        UISwitch *sw = [UISwitch new];
        sw.on = ToneOn() && ToneExists();
        sw.enabled = ToneExists();
        [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return c;
}

- (void)toggle:(UISwitch *)sw { ActivateTone(sw.on); [self.tableView reloadData]; }

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 0) return;
    if (ip.row == 0) {
        if (MakeDemoTone()) { ActivateTone(YES); [self toast:T(@"Tono de ejemplo puesto", @"Sample tone set")]; }
        else [self toast:T(@"No se pudo", @"Failed")];
        [self.tableView reloadData];
    } else if (ip.row == 1) {
        // asCopy:YES = modo copia: iOS copia (y baja de iCloud) el archivo a la app. Sin esto,
        // los archivos que no se dejan "abrir" en su sitio salen en gris y no se pueden elegir.
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio, UTTypeItem] asCopy:YES];
        p.delegate = self; p.allowsMultipleSelection = NO;
        [self presentViewController:p animated:YES completion:nil];
    } else {
        [self preview];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject; if (!u) return;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:nil message:T(@"Convirtiendo…", @"Converting…") preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:wait animated:YES completion:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = ImportTone(u, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            [wait dismissViewControllerAnimated:YES completion:^{
                if (ok) { ActivateTone(YES); [self toast:T(@"Tono puesto", @"Tone set")]; }
                else [self toast:err ?: T(@"No se pudo", @"Failed")];
                [self.tableView reloadData];
            }];
        });
    });
}

- (void)preview {
    if (!ToneExists()) { [self toast:T(@"Primero elige un tono", @"Pick a tone first")]; return; }
    NSError *e = nil;
    self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:TonePath()] error:&e];
    [self.player prepareToPlay]; [self.player play];
}

- (void)toast:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:a animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [a dismissViewControllerAnimated:YES completion:nil]; });
    }];
}
@end
