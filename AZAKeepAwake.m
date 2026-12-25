#import "AZAKeepAwake.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Mantener activo (aza_awake_on / aza_awake_min)
// Reproduce un audio SILENCIOSO en bucle con sesión de audio activa y mezclando con
// otros (mixWithOthers), así WhatsApp sigue despierto en segundo plano y sus mensajes
// entran en el momento -> salta su notificación (y con ella tu tono propio). No tapa el
// audio de WhatsApp (voces/llamadas) porque mezcla. En una llamada el sistema interrumpe
// la sesión: se pausa solo y vuelve al colgar. Tiene un costo de batería.
//  - aza_awake_min: minutos (0 = siempre). Por defecto 15.
//  - No se auto-enciende al abrir: uno lo activa cuando lo necesita.
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSUserDefaults *D(void) { return NSUserDefaults.standardUserDefaults; }
NSString *const kAZAAwakeOn = @"aza_awake_on";
NSString *const kAZAAwakeMin = @"aza_awake_min";

static NSData *SilentWAV(void) {
    int sr = 8000, secs = 1, ch = 1, bits = 16;
    int nsamp = sr * secs, dataLen = nsamp * ch * bits / 8, byteRate = sr * ch * bits / 8;
    NSMutableData *d = [NSMutableData data];
    void (^u32)(uint32_t) = ^(uint32_t v){ uint8_t b[4]={(uint8_t)v,(uint8_t)(v>>8),(uint8_t)(v>>16),(uint8_t)(v>>24)}; [d appendBytes:b length:4]; };
    void (^u16)(uint16_t) = ^(uint16_t v){ uint8_t b[2]={(uint8_t)v,(uint8_t)(v>>8)}; [d appendBytes:b length:2]; };
    [d appendBytes:"RIFF" length:4]; u32(36 + dataLen); [d appendBytes:"WAVE" length:4];
    [d appendBytes:"fmt " length:4]; u32(16); u16(1); u16(ch); u32(sr); u32(byteRate); u16(ch*bits/8); u16(bits);
    [d appendBytes:"data" length:4]; u32(dataLen);
    [d increaseLengthBy:dataLen];   // ceros = silencio
    return d;
}

@interface AZAKeepAwake : NSObject
@property (nonatomic) BOOL running;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSTimer *offTimer;
@property (nonatomic) NSTimeInterval endAt;   // 0 = siempre
+ (instancetype)shared;
- (void)start;
- (void)stop;
- (void)resumeIfNeeded;       // reanuda al abrir si quedó activo
- (NSInteger)remainingSecs;   // -1 = siempre, 0 = apagado
@end

@implementation AZAKeepAwake
+ (instancetype)shared { static AZAKeepAwake *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [AZAKeepAwake new]; }); return s; }
- (instancetype)init {
    if ((self = [super init])) {
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
    }
    return self;
}
- (void)interrupted:(NSNotification *)n {
    NSInteger type = [n.userInfo[AVAudioSessionInterruptionTypeKey] integerValue];
    if (type == AVAudioSessionInterruptionTypeBegan) {
        [self.player pause];
        AZALog(@"⏱️ mantener activo: pausado (llamada/audio)");
    } else {
        if (!self.running) return;
        @try { [[AVAudioSession sharedInstance] setActive:YES error:nil]; } @catch (__unused NSException *e) {}
        [self.player play];
        AZALog(@"⏱️ mantener activo: reanudado");
    }
}
- (void)rearm {
    [self.offTimer invalidate]; self.offTimer = nil; self.endAt = 0;
    NSInteger mins = [D() integerForKey:kAZAAwakeMin];
    if (mins <= 0) { [D() removeObjectForKey:@"aza_awake_end"]; return; }   // siempre
    self.endAt = NSDate.date.timeIntervalSince1970 + mins * 60;
    [D() setDouble:self.endAt forKey:@"aza_awake_end"];   // persistir para reanudar al reabrir
    __weak AZAKeepAwake *ws = self;
    self.offTimer = [NSTimer scheduledTimerWithTimeInterval:mins * 60 repeats:NO block:^(NSTimer *t) { [ws stop]; }];
}
// Enciende el audio sin tocar el temporizador (uso interno).
- (void)startAudio {
    NSError *e = nil;
    AVAudioSession *s = [AVAudioSession sharedInstance];
    [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&e];
    [s setActive:YES error:&e];
    if (!self.player) {
        self.player = [[AVAudioPlayer alloc] initWithData:SilentWAV() error:&e];
        self.player.numberOfLoops = -1;
        self.player.volume = 1.0;
        [self.player prepareToPlay];
    }
    [self.player play];
    self.running = YES;
}
// Al abrir la app: si quedó activo, reanuda respetando el tiempo que faltaba.
- (void)resumeIfNeeded {
    if (self.running || ![D() boolForKey:kAZAAwakeOn]) return;
    NSTimeInterval remaining = -1;   // -1 = siempre
    if ([D() integerForKey:kAZAAwakeMin] > 0) {
        double end = [D() doubleForKey:@"aza_awake_end"];
        remaining = end - NSDate.date.timeIntervalSince1970;
        if (end <= 0 || remaining <= 0) { [self stop]; return; }   // ya venció
    }
    [self startAudio];
    [self.offTimer invalidate]; self.offTimer = nil; self.endAt = 0;
    if (remaining > 0) {
        self.endAt = NSDate.date.timeIntervalSince1970 + remaining;
        __weak AZAKeepAwake *ws = self;
        self.offTimer = [NSTimer scheduledTimerWithTimeInterval:remaining repeats:NO block:^(NSTimer *t) { [ws stop]; }];
    }
    AZALog(@"⏱️ mantener activo: reanudado al abrir (restante=%.0f)", remaining);
}
- (void)start {
    [D() setBool:YES forKey:kAZAAwakeOn];
    if (!self.running) [self startAudio];
    [self rearm];
    AZALog(@"⏱️ mantener activo: ON");
}
- (void)stop {
    self.running = NO;
    [D() setBool:NO forKey:kAZAAwakeOn];
    [self.offTimer invalidate]; self.offTimer = nil; self.endAt = 0;
    [self.player stop];
    @try { [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil]; } @catch (__unused NSException *e) {}
    AZALog(@"⏱️ mantener activo: OFF");
}
- (NSInteger)remainingSecs {
    if (!self.running) return 0;
    if (self.endAt <= 0) return -1;
    NSInteger r = (NSInteger)(self.endAt - NSDate.date.timeIntervalSince1970);
    return r > 0 ? r : 0;
}
@end

// Al arrancar: reanuda como lo dejó el usuario (si quedó activo), respetando el tiempo.
__attribute__((constructor)) static void AZAKeepAwakeLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    [D() registerDefaults:@{ kAZAAwakeMin: @15 }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[AZAKeepAwake shared] resumeIfNeeded];
    });
}

#pragma mark - Pantalla

@implementation AZAKeepAwakeController { NSTimer *_tick; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Mantener activo", @"Keep active");
    [AZATheme styleTable:self.tableView];
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    [self.tableView reloadData];
    _tick = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
        if ([AZAKeepAwake shared].running) [self.tableView reloadData]; }];
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [_tick invalidate]; _tick = nil; }

- (NSArray<NSNumber *> *)opts { return @[@15, @30, @60, @0]; }   // 0 = siempre
- (NSString *)labelFor:(NSInteger)m { return m <= 0 ? T(@"Siempre", @"Always") : m < 60 ? [NSString stringWithFormat:T(@"%ld minutos", @"%ld minutes"), (long)m] : T(@"1 hora", @"1 hour"); }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : (NSInteger)[self opts].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 1 ? T(@"Duración", @"Duration") : nil; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        NSInteger r = [AZAKeepAwake shared].remainingSecs;
        if (r == -1) return T(@"Activo (fijo). Mantiene WhatsApp despierto para que lleguen las notificaciones. Se pausa solo en llamadas. Gasta algo de batería.",
                              @"Active (always). Keeps WhatsApp awake so notifications arrive. Pauses during calls. Uses some battery.");
        if (r > 0) return [NSString stringWithFormat:T(@"Activo · se apaga en %ld:%02ld. Se pausa solo en llamadas.", @"Active · stops in %ld:%02ld. Pauses during calls."), (long)(r/60), (long)(r%60)];
        return T(@"Enciéndelo cuando esperes un mensaje importante. Mantiene WhatsApp despierto para que lleguen las notificaciones con tu tono, aunque esté en segundo plano. Gasta algo de batería.",
                 @"Turn it on when you're expecting an important message. Keeps WhatsApp awake so notifications arrive with your tone. Uses some battery.");
    }
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor;
    if (ip.section == 0) {
        c.textLabel.text = T(@"Mantener activo", @"Keep active");
        UISwitch *sw = [UISwitch new];
        sw.onImage = nil;
        [sw setOn:[AZAKeepAwake shared].running];
        sw.onTintColor = [AZATheme accent];
        [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        NSInteger m = [self opts][ip.row].integerValue;
        c.textLabel.text = [self labelFor:m];
        NSInteger cur = [D() integerForKey:kAZAAwakeMin];
        c.accessoryType = (m == cur) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return c;
}
- (void)toggle:(UISwitch *)sw {
    if (sw.isOn) [[AZAKeepAwake shared] start]; else [[AZAKeepAwake shared] stop];
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;
    NSInteger m = [self opts][ip.row].integerValue;
    [D() setInteger:m forKey:kAZAAwakeMin];
    if ([AZAKeepAwake shared].running) [[AZAKeepAwake shared] start];   // re-arma el temporizador
    [self.tableView reloadData];
}
@end
