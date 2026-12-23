#import "AZAPlaces.h"
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZADB.h"
#import "AZAGeo.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <MapKit/MapKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// =====================================================================
// AZAWhats — Ubicación
// Falsa fija (fake_location) y ruta (fake_route): iOS le entrega la posición a WhatsApp por
// locationManager:didUpdateLocations:. Ahí se cambia por la elegida, así que sirve igual para
// "ubicación actual", "en tiempo real" y el mapa. Solo dentro de WhatsApp.
// Historial: las ubicaciones que ya están en los chats, enviadas y recibidas. No guarda
// recorridos ni sigue a nadie.
// (clases revisadas en WhatsApp 26.49.75)
// =====================================================================

#define PREFS NSUserDefaults.standardUserDefaults
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kPlace = @"aza_fake_place", *const kRoute = @"aza_fake_route", *const kSaved = @"aza_places", *const kFakeChanged = @"AZAFakeChanged";
// lugar: lat, lon, name, info. ruta: from, to (lugares), pts (lat, lon…), len (m), kmh, start (fecha)

static BOOL AZAIsPlace(id p) { return [p isKindOfClass:NSDictionary.class] && [p[@"lat"] isKindOfClass:NSNumber.class] && [p[@"lon"] isKindOfClass:NSNumber.class]; }
static CLLocationCoordinate2D AZACoord(NSDictionary *p) { return CLLocationCoordinate2DMake([p[@"lat"] doubleValue], [p[@"lon"] doubleValue]); }
static NSDictionary *AZAMakePlace(CLLocationCoordinate2D c, NSString *name, NSString *info) {
    return @{ @"lat": @(c.latitude), @"lon": @(c.longitude), @"name": name.length ? name : [NSString stringWithFormat:@"%.5f, %.5f", c.latitude, c.longitude], @"info": info ?: @"" };
}
static NSDictionary *AZARoute(void) {
    NSDictionary *r = [PREFS dictionaryForKey:kRoute];
    return [r[@"pts"] isKindOfClass:NSArray.class] && [r[@"pts"] count] >= 4 && [r[@"kmh"] doubleValue] > 0 ? r : nil;
}
static NSString *AZAMeters(double m) { return m < 1000 ? [NSString stringWithFormat:@"%.0f m", m] : [NSString stringWithFormat:@"%.1f km", m / 1000]; }

#pragma mark - La posición falsa

static BOOL AZARouteOn(void) { return AZAPrefOn(@"fake_route") && AZARoute() && [AZARoute()[@"start"] isKindOfClass:NSDate.class]; }
static BOOL AZAFakeOn(void) { return AZARouteOn() || (AZAPrefOn(@"fake_location") && AZAIsPlace([PREFS dictionaryForKey:kPlace])); }

static CLLocation *AZAFakeNow(void) {
    NSDictionary *r = AZARouteOn() ? AZARoute() : nil;
    CLLocationCoordinate2D c; double course = -1, speed = 0;
    if (r) {
        static NSArray *had; static double *pts; static int n;         // no convertir la ruta cada vez
        @synchronized (kRoute) {
            if (![had isEqualToArray:r[@"pts"]]) {
                had = r[@"pts"]; n = (int)had.count / 2;
                pts = realloc(pts, sizeof(double) * 2 * n);
                for (int i = 0; i < 2 * n; i++) pts[i] = [had[i] doubleValue];
            }
            double mps = [r[@"kmh"] doubleValue] / 3.6;
            speed = azaGeoAlong(pts, n, -[r[@"start"] timeIntervalSinceNow] * mps, &c.latitude, &c.longitude, &course) ? mps : 0;
        }
    } else c = AZACoord([PREFS dictionaryForKey:kPlace]);
    return [[CLLocation alloc] initWithCoordinate:c altitude:0 horizontalAccuracy:8 verticalAccuracy:-1 course:course speed:speed timestamp:NSDate.date];
}

static NSHashTable<CLLocationManager *> *gLive;                     // los que están pidiendo posición (solo en el hilo principal)
static NSTimer *gTick;
static void AZAGive(CLLocationManager *m) {
    id<CLLocationManagerDelegate> d = m.delegate;
    if (AZAFakeOn() && [d respondsToSelector:@selector(locationManager:didUpdateLocations:)]) [d locationManager:m didUpdateLocations:@[AZAFakeNow()]];
}
static void AZATick(void) {                                          // en una ruta hay que ir avisando aunque el teléfono no se mueva
    BOOL need = AZARouteOn() && gLive.count;
    if (need && !gTick) gTick = [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) {
        if (!AZARouteOn() || !gLive.count) { [gTick invalidate]; gTick = nil; return; }
        for (CLLocationManager *m in gLive.allObjects) AZAGive(m);
    }];
}

// Cada clase que recibe posiciones (las de WhatsApp y la de los mapas de Apple) se cambia una vez
static void AZAHookReceiver(id d) {
    SEL s = @selector(locationManager:didUpdateLocations:);
    Class c = d ? object_getClass(d) : Nil;
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return;
    static NSMutableSet *done;
    @synchronized (kPlace) {
        if (!done) done = [NSMutableSet set];
        NSValue *k = [NSValue valueWithPointer:m];
        if ([done containsObject:k]) return;
        [done addObject:k];
        void (*orig)(id, SEL, id, id) = (void *)method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id me, CLLocationManager *mgr, NSArray *l) {
            orig(me, s, mgr, l.count && AZAFakeOn() ? @[AZAFakeNow()] : l);
        }));
    }
}
static void (*oSetDelegate)(id, SEL, id);
static void nSetDelegate(id self, SEL _cmd, id d) { AZAHookReceiver(d); oSetDelegate(self, _cmd, d); }
static CLLocation *(*oLocation)(id, SEL);
static CLLocation *nLocation(id self, SEL _cmd) { CLLocation *l = oLocation(self, _cmd); return l && AZAFakeOn() ? AZAFakeNow() : l; }
static void (*oStart)(id, SEL);
static void nStart(CLLocationManager *self, SEL _cmd) {
    oStart(self, _cmd);
    if (!NSThread.isMainThread) return;
    [gLive addObject:self];
    if (!AZAFakeOn()) return;
    AZATick();
    __weak CLLocationManager *me = self;                             // sin esperar al GPS, que bajo techo tarda
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (me && [gLive containsObject:me]) AZAGive(me); });
}
static void (*oStop)(id, SEL);
static void nStop(CLLocationManager *self, SEL _cmd) { oStop(self, _cmd); if (NSThread.isMainThread) [gLive removeObject:self]; }

static void AZASwap(Class c, SEL s, void *to, void **old) {
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) return;
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)to, method_getTypeEncoding(m))) method_setImplementation(m, (IMP)to);
}

#pragma mark - Avisos y estado

static UIViewController *AZATop(void) {
    UIViewController *t = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) t = w.rootViewController;
    while (t.presentedViewController && !t.presentedViewController.isBeingDismissed) t = t.presentedViewController;
    return t;
}
// WhatsApp no deja compartir "en tiempo real" desde un teléfono vinculado, solo desde el principal
// (WALocationSharingEligibility isDeviceEligibleForLiveLocation). Ahí la ruta sirve para "ubicación actual".
static BOOL AZALinked(void) {
    id ctx = AZAWAContext();
    SEL s = NSSelectorFromString(@"isCompanionDevice");
    return [ctx respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(ctx, s);
}
static void AZATurn(NSString *key, BOOL on);
static void AZAFakeOff(void) {
    for (NSString *k in @[@"fake_route", @"fake_location"]) if ([PREFS boolForKey:k]) AZATurn(k, NO);
    AZALog(@"📍 ubicación falsa: apagada desde el aviso");
    AZAToast(@"location.fill", T(@"Ya sale tu ubicación real", @"Your real location is back"), T(@"Espera a que el mapa se mueva a donde estás y ahí envíala.", @"Wait for the map to move to where you are, then send it."), nil);
}
// Al entrar a "Enviar ubicación": que nadie comparta la falsa (o la verdadera) sin darse cuenta
static void (*oShare)(id, SEL, BOOL);
static void nShare(UIViewController *self, SEL _cmd, BOOL animated) {
    oShare(self, _cmd, animated);
    if (!AZAFakeOn()) return;
    BOOL route = AZARouteOn();
    AZAToastButton(route ? @"location.north.line" : @"mappin.and.ellipse", route ? T(@"Ruta falsa activa", @"Fake route active") : T(@"Ubicación falsa activa", @"Fake location active"),
             [NSString stringWithFormat:T(@"%@. Toca para cambiarla.", @"%@. Tap to change it."), AZAFakeState(route ? @"fake_route" : @"fake_location")], ^{
        UIViewController *vc = route ? [AZARouteController new] : AZAFakePlaceScreen();
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:nav action:NSSelectorFromString(@"dismissAZA")];
        [AZATop() presentViewController:nav animated:YES completion:nil];
    }, T(@"Apagar", @"Turn off"), ^{ AZAFakeOff(); }, 10);
}

BOOL AZAFakeReady(NSString *key) { return [key isEqual:@"fake_route"] ? AZARoute() != nil : AZAIsPlace([PREFS dictionaryForKey:kPlace]); }
void AZAFakeRestart(void) {
    NSMutableDictionary *r = [AZARoute() mutableCopy];
    if (!r) return;
    r[@"start"] = NSDate.date;
    [PREFS setObject:r forKey:kRoute];
}
NSString *AZAFakeState(NSString *key) {
    if (![key isEqual:@"fake_route"]) {
        NSDictionary *p = [PREFS dictionaryForKey:kPlace];
        return AZAIsPlace(p) ? p[@"name"] : T(@"Elige un lugar y WhatsApp lo comparte como tuyo", @"Pick a place and WhatsApp shares it as yours");
    }
    NSDictionary *r = AZARoute();
    if (!r) return T(@"Tu ubicación avanza sola por el camino que elijas", @"Your location moves along the way you pick");
    NSString *way = [NSString stringWithFormat:@"%@ → %@", r[@"from"][@"name"], r[@"to"][@"name"]];
    if (!AZARouteOn()) return way;
    double total = [r[@"len"] doubleValue], left = total - -[r[@"start"] timeIntervalSinceNow] * [r[@"kmh"] doubleValue] / 3.6;
    return [way stringByAppendingFormat:@" · %@", left <= 0 ? T(@"ya llegó", @"arrived") : [NSString stringWithFormat:T(@"faltan %@", @"%@ left"), AZAMeters(left)]];
}
static void AZATurn(NSString *key, BOOL on) {                       // una apaga a la otra
    NSString *other = [key isEqual:@"fake_route"] ? @"fake_location" : @"fake_route";
    [PREFS setBool:on forKey:key];
    if (on) [PREFS setBool:NO forKey:other];
    for (NSString *k in @[key, other]) [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:k];
}

__attribute__((constructor)) static void AZAPlacesLoad(void) {
    gLive = [NSHashTable weakObjectsHashTable];
    Class m = CLLocationManager.class;
    AZASwap(m, @selector(setDelegate:), (void *)nSetDelegate, (void **)&oSetDelegate);
    AZASwap(m, @selector(location), (void *)nLocation, (void **)&oLocation);
    AZASwap(m, @selector(startUpdatingLocation), (void *)nStart, (void **)&oStart);
    AZASwap(m, @selector(stopUpdatingLocation), (void *)nStop, (void **)&oStop);
    AZASwap(objc_getClass("WAShareLocationController"), @selector(viewDidAppear:), (void *)nShare, (void **)&oShare);
    [NSNotificationCenter.defaultCenter addObserverForName:kAZAPrefChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (![@[@"fake_location", @"fake_route"] containsObject:n.object ?: @""]) return;
        AZALog(@"📍 ubicación falsa: %@", AZARouteOn() ? @"ruta" : AZAFakeOn() ? @"fija" : @"no");
        for (CLLocationManager *x in gLive.allObjects) {
            if (AZAFakeOn()) { AZAGive(x); continue; }
            oStop(x, @selector(stopUpdatingLocation)); oStart(x, @selector(startUpdatingLocation));      // que iOS diga ya la verdadera, aunque el teléfono no se mueva
        }
        AZATick();
    }];
}

#pragma mark - Lugares guardados

static NSArray<NSDictionary *> *AZAPlaces(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (id p in [PREFS arrayForKey:kSaved] ?: @[]) if (AZAIsPlace(p)) [a addObject:p];
    return a;
}
static void AZASavePlaces(NSArray *a) { [PREFS setObject:a forKey:kSaved]; }
static BOOL AZASame(NSDictionary *a, NSDictionary *b) { return azaGeoDist([a[@"lat"] doubleValue], [a[@"lon"] doubleValue], [b[@"lat"] doubleValue], [b[@"lon"] doubleValue]) < 8; }
static void AZAKeepPlace(UIViewController *vc, NSDictionary *place, void (^done)(void)) {    // con el nombre que quiera
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Cómo se llama?", @"What's it called?") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = place[@"name"]; f.placeholder = T(@"Casa, trabajo…", @"Home, work…"); f.clearButtonMode = UITextFieldViewModeAlways; f.autocapitalizationType = UITextAutocapitalizationTypeSentences; }];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:T(@"Guardar", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *n = [wa.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSMutableDictionary *p = [place mutableCopy];
        if (n.length) p[@"name"] = n;
        NSMutableArray *all = [NSMutableArray arrayWithObject:p];
        for (NSDictionary *o in AZAPlaces()) if (!AZASame(o, p)) [all addObject:o];
        AZASavePlaces(all);
        if (done) done();
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}

#pragma mark - Elegir en el mapa

@interface AZAMapPicker : UIViewController <MKMapViewDelegate, UISearchBarDelegate, MKLocalSearchCompleterDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSDictionary *place;                    // con cuál empezar
@property (nonatomic, copy) NSString *action, *note;
@property (nonatomic, copy) void (^use)(AZAMapPicker *me, NSDictionary *place);
@end
@implementation AZAMapPicker {
    MKMapView *_map; UISearchBar *_bar; MKLocalSearchCompleter *_try; NSArray<MKLocalSearchCompletion *> *_hits; UITableView *_list;
    UIImageView *_pin; UILabel *_name, *_info; UIButton *_go, *_star; CLGeocoder *_geo; NSDictionary *_now; int _turn; BOOL _named, _placed;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _geo = [CLGeocoder new];
    _bar = [UISearchBar new];
    _bar.placeholder = T(@"Buscar lugar o dirección", @"Search place or address");
    _bar.delegate = self; _bar.searchBarStyle = UISearchBarStyleMinimal; _bar.tintColor = [AZATheme accent];
    self.navigationItem.titleView = _bar;
    _try = [MKLocalSearchCompleter new];
    _try.delegate = self;

    _map = [MKMapView new];
    _map.delegate = self; _map.showsCompass = YES; _map.pitchEnabled = NO;
    _pin = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"mappin" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:40 weight:UIImageSymbolWeightBold]]];
    _pin.tintColor = [AZATheme accent];
    _pin.layer.shadowOpacity = 0.3; _pin.layer.shadowRadius = 3; _pin.layer.shadowOffset = CGSizeMake(0, 2);
    UIView *dot = [UIView new];
    dot.backgroundColor = [AZATheme accent]; dot.layer.cornerRadius = 3;

    _name = AZAText(@"", 17, UIFontWeightSemibold, UIColor.labelColor); _name.numberOfLines = 1;
    _info = AZAText(@"", 13, UIFontWeightRegular, UIColor.secondaryLabelColor); _info.numberOfLines = 2;
    _star = [UIButton buttonWithType:UIButtonTypeSystem];
    _star.tintColor = [AZATheme accent];
    _star.accessibilityLabel = T(@"Guardar lugar", @"Save place");
    [_star addTarget:self action:@selector(keep) forControlEvents:UIControlEventTouchUpInside];
    AZAKeep(_star);
    _go = [UIButton buttonWithType:UIButtonTypeSystem];
    [_go setTitle:self.action ?: T(@"Usar este lugar", @"Use this place") forState:UIControlStateNormal];
    _go.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _go.backgroundColor = [AZATheme accent]; [_go setTitleColor:AZAInkOn([AZATheme accent]) forState:UIControlStateNormal];
    _go.layer.cornerRadius = 14; _go.layer.cornerCurve = kCACornerCurveContinuous;
    [_go.heightAnchor constraintEqualToConstant:50].active = YES;
    [_go addTarget:self action:@selector(done) forControlEvents:UIControlEventTouchUpInside];
    NSMutableArray *parts = [NSMutableArray arrayWithObjects:AZAStack(UILayoutConstraintAxisHorizontal, 10, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[_name, _info]), _star]), _go, nil];
    if (self.note.length) [parts addObject:AZAText(self.note, 12, UIFontWeightRegular, UIColor.secondaryLabelColor)];
    UIStackView *st = AZAStack(UILayoutConstraintAxisVertical, 12, parts);
    UIVisualEffectView *card = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    card.layer.cornerRadius = 22; card.layer.cornerCurve = kCACornerCurveContinuous; card.clipsToBounds = YES;
    [card.contentView addSubview:st];

    _list = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _list.dataSource = self; _list.delegate = self; _list.hidden = YES; _list.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [AZATheme styleTable:_list];
    for (UIView *v in @[_map, dot, _pin, card, _list]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    st.translatesAutoresizingMaskIntoConstraints = NO;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_map.topAnchor constraintEqualToAnchor:self.view.topAnchor], [_map.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_map.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_map.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [dot.widthAnchor constraintEqualToConstant:6], [dot.heightAnchor constraintEqualToConstant:6],
        [dot.centerXAnchor constraintEqualToAnchor:_map.centerXAnchor], [dot.centerYAnchor constraintEqualToAnchor:_map.centerYAnchor],
        [_pin.centerXAnchor constraintEqualToAnchor:_map.centerXAnchor], [_pin.bottomAnchor constraintEqualToAnchor:_map.centerYAnchor],
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12], [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12],
        [card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [st.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:14], [st.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-14],
        [st.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:16], [st.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-16],
        [_list.topAnchor constraintEqualToAnchor:safe.topAnchor], [_list.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_list.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_list.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
    [self show:self.place];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (_placed || !_map.bounds.size.width) return;
    _placed = YES;
    if (AZAIsPlace(self.place)) [_map setRegion:MKCoordinateRegionMakeWithDistance(AZACoord(self.place), 900, 900) animated:NO];
}
- (void)show:(NSDictionary *)p {
    _now = p;
    _name.text = p ? p[@"name"] : T(@"Mueve el mapa", @"Move the map");
    _info.text = p ? p[@"info"] : T(@"El pin marca el lugar", @"The pin marks the place");
    _go.enabled = _star.enabled = p != nil; _go.alpha = p ? 1 : 0.5;
    BOOL kept = NO;
    for (NSDictionary *o in AZAPlaces()) if (p && AZASame(o, p)) kept = YES;
    [_star setImage:[UIImage systemImageNamed:kept ? @"star.fill" : @"star" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21]] forState:UIControlStateNormal];
}
- (void)keep {
    __weak typeof(self) me = self;
    if (_now) AZAKeepPlace(self, _now, ^{ typeof(self) s = me; if (s) [s show:s->_now]; });
}
- (void)done { if (_now && self.use) self.use(self, _now); }

- (void)mapView:(MKMapView *)m regionDidChangeAnimated:(BOOL)a {
    if (!_placed) return;
    if (_named) { _named = NO; return; }                            // venía de una búsqueda: conserva su nombre
    if (!self.place && !_now && m.region.span.latitudeDelta > 20) return;       // el mapa del mundo del principio
    CLLocationCoordinate2D c = m.centerCoordinate;
    if (_now && AZASame(_now, AZAMakePlace(c, nil, nil))) return;
    [self show:AZAMakePlace(c, nil, T(@"Buscando la dirección…", @"Finding the address…"))];
    int turn = ++_turn;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (turn != self->_turn) return;
        [self->_geo cancelGeocode];
        [self->_geo reverseGeocodeLocation:[[CLLocation alloc] initWithLatitude:c.latitude longitude:c.longitude] completionHandler:^(NSArray<CLPlacemark *> *l, NSError *e) {
            if (turn != self->_turn) return;
            CLPlacemark *p = l.firstObject;
            NSMutableArray *rest = [NSMutableArray array];
            for (NSString *s in @[p.subLocality ?: @"", p.locality ?: @"", p.administrativeArea ?: @"", p.country ?: @""]) if (s.length && ![rest containsObject:s] && ![s isEqual:p.name]) [rest addObject:s];
            [self show:AZAMakePlace(c, p.name, p ? [rest componentsJoinedByString:@", "] : T(@"Sin dirección, pero sirve igual", @"No address, but it still works"))];
        }];
    });
}

#pragma mark buscar
- (void)searchBarTextDidBeginEditing:(UISearchBar *)b { [b setShowsCancelButton:YES animated:YES]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)t {
    _list.hidden = !t.length;
    if (t.length) _try.queryFragment = t; else { _hits = @[]; [_list reloadData]; }
}
- (void)searchBarCancelButtonClicked:(UISearchBar *)b { [self closeSearch]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { MKLocalSearchRequest *r = [MKLocalSearchRequest new]; r.naturalLanguageQuery = b.text; if (_now) r.region = _map.region; [self azaFind:r]; }
- (void)closeSearch { _bar.text = @""; _list.hidden = YES; _hits = @[]; [_list reloadData]; [_bar setShowsCancelButton:NO animated:YES]; [_bar resignFirstResponder]; }
- (void)completerDidUpdateResults:(MKLocalSearchCompleter *)c { _hits = c.results; [_list reloadData]; }
- (void)completer:(MKLocalSearchCompleter *)c didFailWithError:(NSError *)e { AZALog(@"📍 buscar: %@", e.localizedDescription); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _hits.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"h"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"h"];
    c.textLabel.text = _hits[ip.row].title; c.detailTextLabel.text = _hits[ip.row].subtitle; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:@"mappin.circle"]; c.imageView.tintColor = [AZATheme accent];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    [self azaFind:[[MKLocalSearchRequest alloc] initWithCompletion:_hits[ip.row]]];
}
- (void)azaFind:(MKLocalSearchRequest *)r {
    [_bar resignFirstResponder];
    __weak typeof(self) me = self;
    [[[MKLocalSearch alloc] initWithRequest:r] startWithCompletionHandler:^(MKLocalSearchResponse *a, NSError *e) {
        typeof(self) s = me;
        MKMapItem *i = a.mapItems.firstObject;
        if (!s) return;
        if (!i) { AZAToast(@"magnifyingglass", T(@"No encontré ese lugar", @"Couldn't find that place"), nil, nil); return; }
        [s closeSearch];
        [s jump:AZAMakePlace(i.placemark.coordinate, i.name, i.placemark.title)];
    }];
}
- (void)jump:(NSDictionary *)p {
    _turn++; _named = YES;
    [self show:p];
    [_map setRegion:MKCoordinateRegionMakeWithDistance(AZACoord(p), 900, 900) animated:NO];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ self->_named = NO; });
}
@end

static AZAMapPicker *AZAPick(NSString *action, NSDictionary *place, NSString *note, void (^use)(AZAMapPicker *me, NSDictionary *place)) {
    AZAMapPicker *m = [AZAMapPicker new];
    m.action = action; m.place = place; m.note = note; m.use = use;
    return m;
}
static void AZALeave(UIViewController *vc) {
    if (vc.navigationController.viewControllers.firstObject != vc) [vc.navigationController popViewControllerAnimated:YES];
    else [vc dismissViewControllerAnimated:YES completion:nil];
}
static void AZAUsePlace(NSDictionary *p) {
    [PREFS setObject:p forKey:kPlace];
    AZATurn(@"fake_location", YES);
    AZAToast(@"mappin.and.ellipse", T(@"Ubicación falsa puesta", @"Fake location set"), [NSString stringWithFormat:T(@"Al compartir tu ubicación saldrá %@.", @"When you share your location, it will show %@."), p[@"name"]], nil);
}
UIViewController *AZAFakePlaceScreen(void) {
    NSDictionary *p = [PREFS dictionaryForKey:kPlace];
    AZAMapPicker *m = AZAPick(T(@"Usar este lugar", @"Use this place"), AZAIsPlace(p) ? p : nil, T(@"Sale en \"ubicación actual\" y en \"tiempo real\". Solo cambia dentro de WhatsApp.", @"Used for \"current\" and \"live\" location. Only changes inside WhatsApp."),
                   ^(AZAMapPicker *me, NSDictionary *place) { AZAUsePlace(place); AZALeave(me); });
    if (AZAPrefSet(@"fake_location")) {
        __weak AZAMapPicker *w = m;
        m.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:T(@"Apagar", @"Turn off") image:nil identifier:nil handler:^(UIAction *a) { AZAFakeOff(); if (w) AZALeave(w); }]];
        m.navigationItem.rightBarButtonItem.tintColor = UIColor.systemRedColor;
    }
    return m;
}

#pragma mark - Ruta

@implementation AZARouteController {
    NSDictionary *_from, *_to; double _kmh; NSArray *_pts; double _len; BOOL _busy, _straight; int _turn; MKMapView *_map;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Ruta falsa", @"Fake route");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 64;
    NSDictionary *r = AZARoute();
    _from = r[@"from"]; _to = r[@"to"]; _pts = r[@"pts"]; _len = [r[@"len"] doubleValue]; _straight = [r[@"straight"] boolValue];
    _kmh = r ? [r[@"kmh"] doubleValue] : 40;
    _map = [MKMapView new];
    _map.delegate = (id<MKMapViewDelegate>)self; _map.userInteractionEnabled = NO; _map.layer.cornerRadius = 12; _map.clipsToBounds = YES;
    [_map.heightAnchor constraintEqualToConstant:190].active = YES;
    [self draw];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (void)draw {
    [_map removeOverlays:_map.overlays]; [_map removeAnnotations:_map.annotations];
    if (!_pts) return;
    NSUInteger n = _pts.count / 2;
    CLLocationCoordinate2D *c = malloc(sizeof(*c) * n);
    for (NSUInteger i = 0; i < n; i++) c[i] = CLLocationCoordinate2DMake([_pts[2 * i] doubleValue], [_pts[2 * i + 1] doubleValue]);
    MKPolyline *l = [MKPolyline polylineWithCoordinates:c count:n];
    free(c);
    [_map addOverlay:l];
    for (NSDictionary *p in @[_from, _to]) { MKPointAnnotation *a = [MKPointAnnotation new]; a.coordinate = AZACoord(p); a.title = p[@"name"]; [_map addAnnotation:a]; }
    MKMapRect box = l.boundingMapRect;
    dispatch_async(dispatch_get_main_queue(), ^{ [self->_map setVisibleMapRect:box edgePadding:UIEdgeInsetsMake(34, 34, 34, 34) animated:NO]; });
}
- (MKOverlayRenderer *)mapView:(MKMapView *)m rendererForOverlay:(id<MKOverlay>)o {
    MKPolylineRenderer *r = [[MKPolylineRenderer alloc] initWithPolyline:(MKPolyline *)o];
    r.strokeColor = [AZATheme accent]; r.lineWidth = 5;
    return r;
}
- (void)work {                                                       // el camino por las calles; si no hay, en línea recta
    _pts = nil;
    if (!_from || !_to) { [self.tableView reloadData]; return; }
    _busy = YES;
    int turn = ++_turn;
    MKDirectionsRequest *q = [MKDirectionsRequest new];
    q.source = [[MKMapItem alloc] initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:AZACoord(_from)]];
    q.destination = [[MKMapItem alloc] initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:AZACoord(_to)]];
    q.transportType = _kmh < 10 ? MKDirectionsTransportTypeWalking : MKDirectionsTransportTypeAutomobile;
    [[[MKDirections alloc] initWithRequest:q] calculateDirectionsWithCompletionHandler:^(MKDirectionsResponse *a, NSError *e) {
        if (turn != self->_turn) return;
        MKPolyline *l = a.routes.firstObject.polyline;
        NSMutableArray *p = [NSMutableArray array];
        self->_straight = l.pointCount < 2;
        if (self->_straight) {
            AZALog(@"📍 ruta en línea recta: %@", e.localizedDescription);
            for (NSDictionary *x in @[self->_from, self->_to]) { [p addObject:x[@"lat"]]; [p addObject:x[@"lon"]]; }
        } else {
            NSUInteger n = l.pointCount, step = MAX(1, n / 700);     // de sobra para que se vea sobre la calle
            for (NSUInteger i = 0; i < n; i = i + step < n || i == n - 1 ? i + step : n - 1) {        // el último siempre va
                CLLocationCoordinate2D c = MKCoordinateForMapPoint(l.points[i]);
                [p addObject:@(round(c.latitude * 1e6) / 1e6)]; [p addObject:@(round(c.longitude * 1e6) / 1e6)];
            }
        }
        double len = 0;
        for (NSUInteger i = 2; i + 1 < p.count; i += 2) len += azaGeoDist([p[i - 2] doubleValue], [p[i - 1] doubleValue], [p[i] doubleValue], [p[i + 1] doubleValue]);
        self->_pts = p; self->_len = len; self->_busy = NO;
        [self draw];
        [self.tableView reloadData];
    }];
    [self.tableView reloadData];
}
- (void)pick:(BOOL)from {
    __weak typeof(self) me = self;
    NSDictionary *fake = [PREFS dictionaryForKey:kPlace];
    NSDictionary *start = from ? _from ?: _to : _to ?: _from;
    AZAMapPicker *m = AZAPick(from ? T(@"Salir de aquí", @"Start here") : T(@"Llegar aquí", @"End here"), start ?: (AZAIsPlace(fake) ? fake : nil), nil, ^(AZAMapPicker *vc, NSDictionary *p) {
        typeof(self) s = me;
        if (s) { if (from) s->_from = p; else s->_to = p; [s work]; }
        AZALeave(vc);
    });
    NSArray *saved = AZAPlaces();
    if (!saved.count) { [self.navigationController pushViewController:m animated:YES]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:from ? T(@"¿De dónde sales?", @"Where do you start?") : T(@"¿A dónde vas?", @"Where are you going?") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Buscar en el mapa", @"Find on the map") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self.navigationController pushViewController:m animated:YES]; }]];
    for (NSDictionary *p in saved.count > 6 ? [saved subarrayWithRange:NSMakeRange(0, 6)] : saved)
        [a addAction:[UIAlertAction actionWithTitle:[@"★ " stringByAppendingString:p[@"name"]] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { if (from) self->_from = p; else self->_to = p; [self work]; }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)start {
    if (!_pts || _busy) return;
    [PREFS setObject:@{ @"from": _from, @"to": _to, @"pts": _pts, @"len": @(_len), @"kmh": @(_kmh), @"straight": @(_straight), @"start": NSDate.date } forKey:kRoute];
    AZATurn(@"fake_route", YES);
    AZALog(@"📍 ruta: %.1f km a %.0f km/h, %lu puntos", _len / 1000, _kmh, (unsigned long)_pts.count / 2);
    AZAToast(@"location.north.line", T(@"Ruta en marcha", @"Route started"), AZALinked() ? T(@"Este teléfono está vinculado: manda tu \"ubicación actual\" y saldrá por donde vas.", @"This is a linked phone: send your \"current location\" and it will show where you are on the way.")
                                                                                                                 : T(@"Ahora comparte tu ubicación en tiempo real en el chat.", @"Now share your live location in the chat."), nil);
    AZALeave(self);
}
- (void)stop { AZATurn(@"fake_route", NO); [self.tableView reloadData]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : (_pts ? 2 : 1) + (AZARouteOn() ? 1 : 0); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s && AZALinked()) return T(@"WhatsApp solo deja compartir \"en tiempo real\" desde el teléfono principal, y este está vinculado. Aquí puedes mandar tu \"ubicación actual\": cada vez que la mandes saldrá el punto por donde va la ruta.",
                                   @"WhatsApp only allows \"live\" sharing from the main phone, and this one is linked. Here you can send your \"current location\": each time, it shows where the route is.");
    return s == 0 ? nil : T(@"Al llegar, se queda en el destino. Si WhatsApp está cerrado del todo no avanza en el chat; al volver a abrirlo sigue donde tocaría.",
                            @"On arrival it stays at the destination. If WhatsApp is fully closed it won't move in the chat; when reopened it continues where it should be.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UIColor *ink = UIColor.labelColor;
    UITableViewCell *c;
    if (ip.section == 0 && ip.row < 2) {
        NSDictionary *p = ip.row ? _to : _from;
        c = AZACardRow(ip.row ? @"mappin.and.ellipse" : @"circle.circle", ink, ip.row ? T(@"Hasta", @"To") : T(@"Desde", @"From"), ink, nil, p ? p[@"name"] : T(@"Elegir", @"Choose"), @[AZAArrow()]);
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    if (ip.section == 0) {
        __weak typeof(self) me = self;
        NSArray *o = @[@[@5, T(@"A pie", @"Walking")], @[@15, T(@"En bici", @"By bike")], @[@25, T(@"Con tráfico", @"In traffic")], @[@40, T(@"En carro", @"By car")], @[@80, T(@"Carretera", @"Highway")]];
        return AZACardMenu(@"speedometer", T(@"Cómo vas", @"How you go"), [NSString stringWithFormat:@"%.0f km/h", _kmh], o, (NSInteger)_kmh, ^(NSInteger v) {
            typeof(self) s = me;
            if (!s) return;
            BOOL again = (s->_kmh < 10) != (v < 10);                 // a pie hay otros caminos
            s->_kmh = v;
            if (again) [s work]; else [s.tableView reloadData];
        });
    }
    if (_pts && ip.row == 0) {
        double min = _len / 1000 / _kmh * 60;
        NSString *time = min < 60 ? [NSString stringWithFormat:@"%.0f min", MAX(1, min)] : [NSString stringWithFormat:@"%d h %d min", (int)(min / 60), (int)min % 60];
        NSString *sum = [NSString stringWithFormat:@"%@ · %@%@", AZAMeters(_len), time, _straight ? T(@" · en línea recta (no hallé calles)", @" · straight line (no roads found)") : @""];
        return AZACard(AZAStack(UILayoutConstraintAxisVertical, 10, @[_map, AZAText(sum, 15, UIFontWeightSemibold, ink)]), 12);
    }
    if (AZARouteOn() && ip.row == [self tableView:t numberOfRowsInSection:1] - 1) {
        c = AZACardRow(@"stop.circle", UIColor.systemRedColor, T(@"Detener la ruta", @"Stop the route"), UIColor.systemRedColor, nil, AZAFakeState(@"fake_route"), @[]);
    } else {
        NSString *info = _busy ? T(@"Buscando el camino…", @"Finding the way…") : _pts ? T(@"Empieza a avanzar desde ahora", @"Starts moving from now") : T(@"Elige de dónde a dónde", @"Choose from where to where");
        c = AZACardRow(@"play.circle", _pts ? [AZATheme accent] : UIColor.secondaryLabelColor, AZARouteOn() ? T(@"Empezar de nuevo", @"Start over") : T(@"Empezar la ruta", @"Start the route"), _pts ? [AZATheme accent] : UIColor.secondaryLabelColor, nil, info, @[]);
    }
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) { if (ip.row < 2) [self pick:ip.row == 0]; return; }
    if (_pts && ip.row == 0) return;
    if (AZARouteOn() && ip.row == [self tableView:t numberOfRowsInSection:1] - 1) [self stop]; else [self start];
}
@end

#pragma mark - Qué hacer con un lugar

static void AZAPlaceMenu(UIViewController *vc, UIView *from, NSDictionary *p, BOOL saved, void (^changed)(void)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:p[@"name"] message:[p[@"info"] length] ? p[@"info"] : nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Usar como mi ubicación", @"Use as my location") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { AZAUsePlace(p); if (changed) changed(); }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Abrir en Mapas", @"Open in Maps") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        MKMapItem *i = [[MKMapItem alloc] initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:AZACoord(p)]];
        i.name = p[@"name"];
        [i openInMapsWithLaunchOptions:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Copiar enlace", @"Copy link") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"https://maps.google.com/?q=%.6f,%.6f", [p[@"lat"] doubleValue], [p[@"lon"] doubleValue]];
        AZAToast(@"link", T(@"Enlace copiado", @"Link copied"), nil, nil);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:saved ? T(@"Cambiar nombre", @"Rename") : T(@"Guardar lugar", @"Save place") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { AZAKeepPlace(vc, p, changed); }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = from; a.popoverPresentationController.sourceRect = from.bounds;
    [vc presentViewController:a animated:YES completion:nil];
}

@implementation AZASavedPlacesController { NSMutableArray<NSDictionary *> *_all; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Ubicaciones guardadas", @"Saved locations");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self load]; }
- (void)load { _all = [AZAPlaces() mutableCopy]; [self.tableView reloadData]; }
- (void)add {
    [self.navigationController pushViewController:AZAPick(T(@"Guardar este lugar", @"Save this place"), _all.firstObject, nil, ^(AZAMapPicker *me, NSDictionary *p) { AZAKeepPlace(me, p, ^{ AZALeave(me); }); }) animated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, _all.count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_all.count) return AZACardTitle(T(@"Tus lugares, a la mano", @"Your places, at hand"), T(@"Guarda los que más usas: casa, trabajo, el negocio. Toca + para agregar uno.", @"Save the ones you use most: home, work, the shop. Tap + to add one."));
    NSDictionary *p = _all[ip.row];
    UITableViewCell *c = AZACardRow(@"star", [AZATheme accent], p[@"name"], UIColor.labelColor, nil, [p[@"info"] length] ? p[@"info"] : nil, @[AZAArrow()]);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!_all.count) { [self add]; return; }
    __weak typeof(self) me = self;
    AZAPlaceMenu(self, [t cellForRowAtIndexPath:ip], _all[ip.row], YES, ^{ [me load]; });
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_all.count) return nil;
    return [UISwipeActionsConfiguration configurationWithActions:@[[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:T(@"Borrar", @"Delete")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { [self->_all removeObjectAtIndex:ip.row]; AZASavePlaces(self->_all); done(YES); [self load]; }]]];
}
@end

#pragma mark - Historial: lo que ya está en los chats

@implementation AZAPlaceHistoryController { NSArray<NSDictionary *> *_all; BOOL _ready; UISegmentedControl *_side; }     // lugar + pk, mine, date, chat
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Historial de ubicaciones", @"Location history");
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 66;
    _side = [[UISegmentedControl alloc] initWithItems:@[T(@"Todas", @"All"), T(@"Enviadas", @"Sent"), T(@"Recibidas", @"Received")]];
    _side.selectedSegmentIndex = 0;
    [_side addTarget:self.tableView action:@selector(reloadData) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = _side;
    NSMutableDictionary<NSNumber *, AZAChat *> *chats = [NSMutableDictionary dictionary];
    for (AZAChat *c in AZAChatList()) chats[@(c.pk)] = c;
    __weak typeof(self) me = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *out = [NSMutableArray array];
        sqlite3 *db = AZADBOpen();
        if (db && AZAColumns(db, @"ZWAMESSAGE", @[@"ZCHATSESSION", @"ZISFROMME", @"ZMESSAGETYPE", @"ZMESSAGEDATE", @"ZMEDIAITEM"]) && AZAColumns(db, @"ZWAMEDIAITEM", @[@"ZLATITUDE", @"ZLONGITUDE", @"ZVCARDNAME"]))
            // 5 = ubicación. Las de tiempo real no entran: esto no sigue a nadie
            AZARows(db, @"SELECT m.ZCHATSESSION, m.ZISFROMME, m.ZMESSAGEDATE, i.ZLATITUDE, i.ZLONGITUDE, i.ZVCARDNAME FROM ZWAMESSAGE m JOIN ZWAMEDIAITEM i ON i.Z_PK = m.ZMEDIAITEM "
                         "WHERE m.ZMESSAGETYPE = 5 AND i.ZLATITUDE IS NOT NULL ORDER BY m.ZMESSAGEDATE DESC LIMIT 600", ^(sqlite3_stmt *s) {
                double la = sqlite3_column_double(s, 3), lo = sqlite3_column_double(s, 4);
                NSNumber *pk = @(sqlite3_column_int64(s, 0));
                if ((!la && !lo) || !CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(la, lo)) || !chats[pk]) return;       // los chats bloqueados no salen
                NSMutableArray *w = [[AZAText8(s, 5) componentsSeparatedByString:@"\n"] mutableCopy];
                NSString *name = w.count && [w[0] length] ? w[0] : nil;
                if (w.count) [w removeObjectAtIndex:0];
                NSMutableDictionary *p = [AZAMakePlace(CLLocationCoordinate2DMake(la, lo), name, [w componentsJoinedByString:@", "]) mutableCopy];
                p[@"pk"] = pk; p[@"mine"] = @(sqlite3_column_int(s, 1) != 0); p[@"date"] = [NSDate dateWithTimeIntervalSinceReferenceDate:sqlite3_column_double(s, 2)];
                p[@"chat"] = chats[pk].name ?: @"";
                [out addObject:p];
            });
        sqlite3_close(db);
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) s = me;
            if (!s) return;
            AZALog(@"📍 historial: %lu ubicaciones", (unsigned long)out.count);
            s->_all = out; s->_ready = YES;
            [s.tableView reloadData];
        });
    });
}
- (NSArray<NSDictionary *> *)rows {
    NSInteger i = _side.selectedSegmentIndex;
    return i ? [_all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"mine == %@", @(i == 1)]] : _all;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, [self rows].count); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"Son las ubicaciones que ya están en tus chats. Las de tiempo real no se guardan.", @"These are the locations already in your chats. Live locations aren't saved.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *r = [self rows];
    if (!r.count) return AZACardTitle(_ready ? T(@"No hay ubicaciones aquí", @"No locations here") : T(@"Buscando…", @"Looking…"), nil);
    NSDictionary *p = r[ip.row];
    BOOL mine = [p[@"mine"] boolValue];
    NSString *info = [NSString stringWithFormat:@"%@ · %@", [NSString stringWithFormat:mine ? T(@"Enviada a %@", @"Sent to %@") : T(@"De %@", @"From %@"), p[@"chat"]],
                      [NSDateFormatter localizedStringFromDate:p[@"date"] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]];
    UITableViewCell *c = AZACardRow(mine ? @"arrow.up.right.circle" : @"arrow.down.left.circle", mine ? [AZATheme accent] : UIColor.labelColor, p[@"name"], UIColor.labelColor, nil, info, @[AZAArrow()]);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *r = [self rows];
    if (!r.count) return;
    NSDictionary *p = r[ip.row];
    AZAPlaceMenu(self, [t cellForRowAtIndexPath:ip], @{ @"lat": p[@"lat"], @"lon": p[@"lon"], @"name": p[@"name"], @"info": p[@"info"] }, NO, nil);
}
@end
