#import "AZAAwake.h"
#import <CoreLocation/CoreLocation.h>
#import <objc/runtime.h>
#import "AZACards.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Revisar con WhatsApp cerrado (background_mode, wake_move) y qué lo despierta (wake_log)
//
// Por qué no llegan los avisos con WhatsApp cerrado: su servidor los manda a la app llamada
// net.whatsapp.WhatsApp. Firmada con otro nombre, Apple no los puede entregar.
//
// WhatsApp anota por qué se despertó (setAppWakeReason:): 1 aviso de Apple, 2 aviso de llamada
// (VoIP), 3 tarea de iOS, 4 lo abrió la persona. Aquí se guarda cada vez, para saber qué funciona
// con cada firma: al cambiar de bundle se ve si empiezan a llegar los de tipo 1 y 2.
//
// Lo que se hace para despertarlo, sin audio:
//   · La tarea que WhatsApp ya trae (com.whatsapp.background_fetch) se pide para cuanto antes, y al
//     conectar se le dan unos segundos para que entren los mensajes. Cuándo toca lo decide iOS.
//   · Al salir, WhatsApp se queda conectado el rato que iOS permite (unos 25 s) en vez de cortar ya.
//     Se usa su propio mecanismo (beginSystemPreventingSuspensionWithName:) y se suelta antes del límite:
//     pasarse haría que iOS lo cierre.
//   · Si la persona quiere, también al moverse de lugar (cambio importante de ubicación, unos 500 m).
//     Las coordenadas no se miran ni se guardan.
// Se descartó la tarea larga de iOS 26 (BGContinuedProcessingTask): es para trabajos de minutos que
// avanzan, iOS la corta si no hay progreso y con el teléfono bloqueado se detiene.
// (nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kLog = @"aza_wake_log", *const kPush = @"aza_push_state";     // @[@[segundos, motivo]] ; registro con Apple
enum { kApple = 1, kVoIP = 2, kTask = 3, kOwner = 4, kMoved = 5 };
enum { kSoon = 5 * 60, kStay = 20, kLeave = 25, kSpare = 8 };       // pedir la tarea para dentro de 5 min; quedarse; soltar con 8 s de sobra

@interface NSObject (AZAAwake)
+ (id)currentProcess;
- (void)resetSuspendingIfNeeded;
- (id)beginSystemPreventingSuspensionWithName:(NSString *)name;
- (void)endSystemPreventingSuspensionForReferenceToken:(id)token completionHandler:(void (^)(void))done;
@end

#pragma mark - Registro

static NSArray<NSArray<NSNumber *> *> *AZAWakes(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (id x in [NSUserDefaults.standardUserDefaults arrayForKey:kLog])
        if ([x isKindOfClass:NSArray.class] && [x count] == 2 && [x[0] isKindOfClass:NSNumber.class] && [x[1] isKindOfClass:NSNumber.class]) [a addObject:x];
    return a;
}
static NSString *AZAWhy(int r) {
    return r == kApple ? T(@"Aviso de Apple", @"Apple notification") : r == kVoIP ? T(@"Aviso de llamada", @"Call notification")
         : r == kTask ? T(@"iOS, a ratos", @"iOS, now and then") : r == kMoved ? T(@"Te moviste de lugar", @"You moved") : T(@"No se sabe", @"Unknown");
}
static NSString *AZAIcon(int r) { return r == kApple ? @"bell" : r == kVoIP ? @"phone" : r == kTask ? @"clock.arrow.circlepath" : r == kMoved ? @"location" : @"questionmark.circle"; }
static void AZANote(int why) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;      // con WhatsApp abierto no es despertar
        double now = NSDate.date.timeIntervalSince1970;
        NSMutableArray *a = [AZAWakes() mutableCopy];
        NSArray *last = a.lastObject;
        if (last && [last[1] intValue] == why && now - [last[0] doubleValue] < 20) return;                 // la misma vez, dicha dos veces
        [a addObject:@[@(floor(now)), @(why)]];
        while (a.count > 200) [a removeObjectAtIndex:0];
        [NSUserDefaults.standardUserDefaults setObject:a forKey:kLog];
        AZALog(@"🌙 lo despertó: %@", @[@"?", @"aviso de Apple", @"aviso de llamada", @"tarea de iOS", @"la persona", @"moverse"][MIN(5, MAX(0, why))]);
    });
}
NSString *AZAAwakeText(void) {
    if (!AZAPrefSet(@"background_mode")) return nil;
    NSArray *all = AZAWakes();
    if (!all.count) return T(@"Todavía no lo ha despertado nada", @"Nothing has woken it up yet");
    int today = 0;
    for (NSArray *w in all) if ([NSCalendar.currentCalendar isDateInToday:[NSDate dateWithTimeIntervalSince1970:[w[0] doubleValue]]]) today++;
    NSDate *last = [NSDate dateWithTimeIntervalSince1970:[[all.lastObject firstObject] doubleValue]];
    NSString *at = [NSDateFormatter localizedStringFromDate:last dateStyle:today ? NSDateFormatterNoStyle : NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    return [NSString stringWithFormat:T(@"Hoy se despertó %d %@ · última: %@", @"Woke up %d %@ today · last: %@"), today, today == 1 ? T(@"vez", @"time") : T(@"veces", @"times"), at];
}

#pragma mark - Quedarse despierto un rato

static id gToken;
static CFAbsoluteTime gUntil;
static UIBackgroundTaskIdentifier gTask;
static void AZALetGo(void) {
    id t = gToken;
    gToken = nil;
    if (!t) return;
    id p = [objc_getClass("WAProcessBase") currentProcess];
    UIBackgroundTaskIdentifier mine = gTask;
    gTask = UIBackgroundTaskInvalid;
    [p endSystemPreventingSuspensionForReferenceToken:t completionHandler:nil];
    if (mine != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:mine];
}
static void AZACheck(void) {
    if (!gToken) return;
    UIApplication *app = UIApplication.sharedApplication;
    if (app.applicationState == UIApplicationStateActive || CFAbsoluteTimeGetCurrent() >= gUntil || app.backgroundTimeRemaining < kSpare) { AZALetGo(); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ AZACheck(); });
}
static void AZAHold(double secs, BOOL wake) {                       // en el hilo principal
    static int can = -1;
    Class c = objc_getClass("WAProcessBase");
    id p = [c respondsToSelector:@selector(currentProcess)] ? [c currentProcess] : nil;
    if (can < 0 && p) {
        const char *want[] = { "@24@0:8@16", "v32@0:8@16@?24", "v16@0:8" };
        SEL s[] = { @selector(beginSystemPreventingSuspensionWithName:), @selector(endSystemPreventingSuspensionForReferenceToken:completionHandler:), @selector(resetSuspendingIfNeeded) };
        can = 1;
        for (int i = 0; i < 3; i++) { Method m = class_getInstanceMethod([p class], s[i]); if (!m || strcmp(method_getTypeEncoding(m) ?: "", want[i])) can = 0; }
        if (!can) AZALog(@"🌙 segundo plano: esta versión de WhatsApp se duerme distinto");
    }
    if (can != 1 || !p) return;
    gUntil = MAX(gUntil, CFAbsoluteTimeGetCurrent() + secs);
    if (gToken) return;
    gUntil = CFAbsoluteTimeGetCurrent() + secs;
    gTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"aza" expirationHandler:^{ AZALetGo(); }];
    if (wake) [p resetSuspendingIfNeeded];                         // lo mismo que hace WhatsApp cuando le llega un aviso: vuelve a conectar
    gToken = [p beginSystemPreventingSuspensionWithName:@"aza"];
    AZACheck();
}

#pragma mark - Al moverse

@interface AZAMover : NSObject <CLLocationManagerDelegate>
@end
@implementation AZAMover { CLLocationManager *_m; BOOL _on; void (^_asked)(BOOL); }
+ (instancetype)shared { static AZAMover *x; static dispatch_once_t once; dispatch_once(&once, ^{ x = [self new]; }); return x; }
- (CLLocationManager *)manager { if (!_m) { _m = [CLLocationManager new]; _m.delegate = self; } return _m; }
- (CLAuthorizationStatus)status { return [self manager].authorizationStatus; }
- (void)sync {
    BOOL want = AZAPrefOn(@"background_mode") && AZAPrefOn(@"wake_move");
    if (!want && !_m) return;
    want = want && [self status] == kCLAuthorizationStatusAuthorizedAlways && CLLocationManager.significantLocationChangeMonitoringAvailable;
    if (want == _on) return;
    _on = want;
    if (want) [_m startMonitoringSignificantLocationChanges]; else [_m stopMonitoringSignificantLocationChanges];
    AZALog(@"🌙 despertar al moverse: %@", want ? @"puesto" : @"quitado");
}
- (void)ask:(void (^)(BOOL))done {
    CLAuthorizationStatus s = [self status];
    if (s == kCLAuthorizationStatusAuthorizedAlways) { done(YES); return; }
    if (s == kCLAuthorizationStatusDenied || s == kCLAuthorizationStatusRestricted) { done(NO); return; }
    _asked = [done copy];
    [[self manager] requestAlwaysAuthorization];
    // Si ya dio "Mientras se usa" y dice que no a "Siempre", iOS no contesta nada
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self answer]; });
}
- (void)answer { void (^a)(BOOL) = _asked; _asked = nil; if (a) a([self status] == kCLAuthorizationStatusAuthorizedAlways); }
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)m {
    CLAuthorizationStatus s = m.authorizationStatus;
    if (_asked && s != kCLAuthorizationStatusNotDetermined && s != kCLAuthorizationStatusAuthorizedWhenInUse) [self answer];
    [self sync];
}
- (void)locationManager:(CLLocationManager *)m didUpdateLocations:(NSArray<CLLocation *> *)l {     // el lugar no se usa
    if (!_on || UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
    AZANote(kMoved);
    AZAHold(kStay, YES);
}
- (void)locationManager:(CLLocationManager *)m didFailWithError:(NSError *)e { AZALog(@"🌙 despertar al moverse: error %ld", (long)e.code); }
@end
void AZAMoveAsk(void (^done)(BOOL)) { [AZAMover.shared ask:^(BOOL ok) { done(ok); [AZAMover.shared sync]; }]; }

#pragma mark - Ganchos

static char kTurn;
static NSDate *(*oWhen)(id, SEL);
static NSDate *nWhen(id self, SEL _cmd) {
    NSDate *d = oWhen(self, _cmd);                                 // nil: cuanto antes
    if (!d || !AZAPrefOn(@"background_mode")) return d;
    return [d earlierDate:[NSDate dateWithTimeIntervalSinceNow:kSoon]];
}
static void (*oRun)(id, SEL), (*oCancel)(id, SEL), (*oConnected)(id, SEL);
static void nRun(id self, SEL _cmd) {
    objc_setAssociatedObject(self, &kTurn, NSObject.new, OBJC_ASSOCIATION_RETAIN);
    oRun(self, _cmd);
}
static void nCancel(id self, SEL _cmd) {                            // iOS dijo que ya
    objc_setAssociatedObject(self, &kTurn, nil, OBJC_ASSOCIATION_RETAIN);
    oCancel(self, _cmd);
}
static void nConnected(id self, SEL _cmd) {                         // conectó: aquí WhatsApp da la tarea por terminada
    id turn = objc_getAssociatedObject(self, &kTurn);
    if (!turn || !AZAPrefOn(@"background_mode")) { oConnected(self, _cmd); return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) { oConnected(self, _cmd); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(self, &kTurn) != turn) return;     // ya la cortó iOS, o es otra vuelta
            objc_setAssociatedObject(self, &kTurn, nil, OBJC_ASSOCIATION_RETAIN);
            AZALog(@"🌙 revisión terminada");
            oConnected(self, _cmd);
        });
    });
}

static void (*oWoke)(id, SEL, int);
static void nWoke(id self, SEL _cmd, int why) {
    oWoke(self, _cmd, why);
    if (why >= kApple && why <= kTask) AZANote(why);
}
static void AZAPushSay(NSString *s) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([[d stringForKey:kPush] isEqual:s]) return;
    [d setObject:s forKey:kPush];
    AZALog(@"🌙 avisos de Apple: %@", s);
}
static void (*oToken)(id, SEL, id, NSData *), (*oNoToken)(id, SEL, id, NSError *);
static void nToken(id self, SEL _cmd, id app, NSData *t) { AZAPushSay(@"ok"); oToken(self, _cmd, app, t); }
static void nNoToken(id self, SEL _cmd, id app, NSError *e) { AZAPushSay([NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code]); oNoToken(self, _cmd, app, e); }

typedef struct { const char *sel, *types; void *to; void **old; } AZAHook;
static BOOL AZAPutAll(const char *cls, AZAHook *h, int n) {          // o todos, o ninguno
    Class c = objc_getClass(cls);
    for (int i = 0; i < n; i++) {
        Method m = c ? class_getInstanceMethod(c, sel_registerName(h[i].sel)) : NULL;
        if (!m || strcmp(method_getTypeEncoding(m) ?: "", h[i].types)) { AZALog(@"🌙 segundo plano: cambió %s", h[i].sel); return NO; }
    }
    for (int i = 0; i < n; i++) {
        Method m = class_getInstanceMethod(c, sel_registerName(h[i].sel));
        *h[i].old = (void *)method_getImplementation(m);
        if (!class_addMethod(c, method_getName(m), (IMP)h[i].to, h[i].types)) method_setImplementation(m, (IMP)h[i].to);
    }
    return YES;
}
__attribute__((constructor)) static void AZAAwakeLoad(void) {
    AZAHook fetch[] = {
        { "earliestBeginDate", "@16@0:8", (void *)nWhen, (void **)&oWhen },
        { "run", "v16@0:8", (void *)nRun, (void **)&oRun },
        { "cancel", "v16@0:8", (void *)nCancel, (void **)&oCancel },
        { "xmppConnectionIsConnected", "v16@0:8", (void *)nConnected, (void **)&oConnected },
    }, woke[] = { { "setAppWakeReason:", "v20@0:8i16", (void *)nWoke, (void **)&oWoke } }, push[] = {
        { "application:didRegisterForRemoteNotificationsWithDeviceToken:", "v32@0:8@16@24", (void *)nToken, (void **)&oToken },
        { "application:didFailToRegisterForRemoteNotificationsWithError:", "v32@0:8@16@24", (void *)nNoToken, (void **)&oNoToken },
    };
    AZAPutAll("WABackgroundFetchTask", fetch, 4);
    AZAPutAll("WAApplication", woke, 1);
    AZAPutAll("WhatsAppAppDelegate", push, 2);
    gTask = UIBackgroundTaskInvalid;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // Si iOS lo abre por haberse movido, el aviso solo llega si esto ya está puesto al terminar de abrir
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { [AZAMover.shared sync]; }];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if ([@[@"background_mode", @"wake_move"] containsObject:n.object ?: @""]) [AZAMover.shared sync]; }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { if (AZAPrefOn(@"background_mode")) AZAHold(kLeave, NO); }];
}

#pragma mark - Pantalla

@implementation AZAWakesController { NSArray<NSArray *> *_all; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Qué lo despierta", @"What wakes it up");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 60;
    _all = AZAWakes().reverseObjectEnumerator.allObjects;
}
- (int)count:(int)why today:(BOOL)today {
    int n = 0;
    for (NSArray *w in _all) if ([w[1] intValue] == why && (!today || [NSCalendar.currentCalendar isDateInToday:[NSDate dateWithTimeIntervalSince1970:[w[0] doubleValue]]])) n++;
    return n;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 4 : s == 1 ? 2 : MAX(1, MIN(60, _all.count)); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? T(@"Hoy", @"Today") : s == 1 ? T(@"Avisos de Apple", @"Apple notifications") : T(@"Últimas veces", @"Latest"); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 1 ? T(@"WhatsApp manda sus avisos a la app con el nombre original. Si aquí nunca llega uno, es por el nombre con que está firmada.", @"WhatsApp sends its notifications to the app with the original name. If none ever arrives here, it's because of the name it's signed with.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c;
    UIColor *tint = [AZATheme accent];
    if (ip.section == 0) {
        int why = (int[]){ kTask, kMoved, kApple, kVoIP }[ip.row], n = [self count:why today:YES];
        c = AZACardRow(AZAIcon(why), tint, AZAWhy(why), UIColor.labelColor, nil, nil, @[AZABadge([NSString stringWithFormat:@"%d", n], n ? tint : UIColor.systemGrayColor)]);
    } else if (ip.section == 1) {
        NSString *s = [NSUserDefaults.standardUserDefaults stringForKey:kPush];
        int ever = [self count:kApple today:NO] + [self count:kVoIP today:NO];
        c = ip.row == 0
            ? AZACardRow(@"antenna.radiowaves.left.and.right", tint, [s isEqual:@"ok"] ? T(@"Apple dio permiso de recibir", @"Apple allows receiving") : s ? T(@"Apple no dio permiso", @"Apple doesn't allow it") : T(@"Sin respuesta de Apple todavía", @"No answer from Apple yet"), UIColor.labelColor, nil, [s isEqual:@"ok"] ? nil : s, nil)
            : AZACardRow(ever ? @"checkmark.circle" : @"xmark.circle", tint, ever ? [NSString stringWithFormat:T(@"Han llegado %d", @"%d have arrived"), ever] : T(@"No ha llegado ninguno", @"None has arrived"), UIColor.labelColor, nil, NSBundle.mainBundle.bundleIdentifier, nil);
    } else if (!_all.count) c = AZACardTitle(T(@"Nada todavía", @"Nothing yet"), T(@"Sal de WhatsApp sin cerrarlo deslizando, y vuelve a mirar en unas horas.", @"Leave WhatsApp without swiping it away, and look again in a few hours."));
    else {
        NSArray *w = _all[ip.row];
        c = AZACardRow(AZAIcon([w[1] intValue]), UIColor.secondaryLabelColor, AZAWhy([w[1] intValue]), UIColor.labelColor, nil,
                       [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:[w[0] doubleValue]] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle], nil);
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}
@end
