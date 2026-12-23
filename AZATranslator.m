#import <UIKit/UIKit.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import <objc/runtime.h>
#import "AZAAlerts.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Traductor al enviar (translator)
// Mantener presionado el botón de enviar abre un menú de idiomas; el texto se cambia por su
// traducción y la persona lo revisa antes de enviarlo. Traduce el iPhone (Apple, iOS 18):
// nada sale a otro servidor. Lo que llega ya lo traduce WhatsApp con su propio menú.
// Si WhatsApp tiene su menú en ese botón (programar, ver una vez), queda dentro del nuestro.
// (botón, textos y nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

@interface NSObject (AZATranslator)
+ (BOOL)available;
+ (void)translate:(NSString *)text from:(NSString *)from to:(NSString *)to in:(UIViewController *)host done:(void (^)(NSString *text, NSString *bad))done;
- (id)composerView;
- (id)sendButton;
- (id)textView;
- (id)richText;
- (void)setRichText:(id)rich;
- (UILongPressGestureRecognizer *)longPressGestureRecognizer;
- (NSString *)analyticsIdentifier;
@end

#pragma mark - Idiomas

// código, bandera, español, inglés
static NSArray<NSArray<NSString *> *> *AZALangs(void) {
    return @[@[@"en", @"🇺🇸", @"Inglés", @"English"], @[@"fr", @"🇫🇷", @"Francés", @"French"], @[@"it", @"🇮🇹", @"Italiano", @"Italian"],
             @[@"pt-BR", @"🇧🇷", @"Portugués", @"Portuguese"], @[@"de", @"🇩🇪", @"Alemán", @"German"], @[@"es", @"🇪🇸", @"Español", @"Spanish"],
             @[@"ar", @"🇸🇦", @"Árabe", @"Arabic"], @[@"zh-Hans", @"🇨🇳", @"Chino", @"Chinese"], @[@"ko", @"🇰🇷", @"Coreano", @"Korean"],
             @[@"hi", @"🇮🇳", @"Hindi", @"Hindi"], @[@"nl", @"🇳🇱", @"Holandés", @"Dutch"], @[@"id", @"🇮🇩", @"Indonesio", @"Indonesian"],
             @[@"ja", @"🇯🇵", @"Japonés", @"Japanese"], @[@"pl", @"🇵🇱", @"Polaco", @"Polish"], @[@"ru", @"🇷🇺", @"Ruso", @"Russian"],
             @[@"th", @"🇹🇭", @"Tailandés", @"Thai"], @[@"tr", @"🇹🇷", @"Turco", @"Turkish"], @[@"uk", @"🇺🇦", @"Ucraniano", @"Ukrainian"], @[@"vi", @"🇻🇳", @"Vietnamita", @"Vietnamese"]];
}
static NSString *AZABase(NSString *code) { return [code componentsSeparatedByString:@"-"].firstObject.lowercaseString ?: @""; }
static NSString *AZALangName(NSString *code) {
    for (NSArray *l in AZALangs()) if ([AZABase(l[0]) isEqualToString:AZABase(code)]) return [T(l[2], l[3]) lowercaseString];
    return code ?: @"";
}
// En qué idioma está. nil: no se sabe, que decida Apple. Con textos cortos se confunde: pesa más el idioma del teléfono
static NSString *AZASource(NSString *text, NSString *target) {
    NSString *mine = AZABase(NSLocale.preferredLanguages.firstObject), *to = AZABase(target);
    NLLanguageRecognizer *r = [NLLanguageRecognizer new];
    NSMutableDictionary *hint = [@{ @"es": @0.4, @"en": @0.2 } mutableCopy];
    if (mine.length) hint[mine] = @0.6;
    r.languageHints = hint;
    [r processString:text];
    NSDictionary<NLLanguage, NSNumber *> *h = [r languageHypothesesWithMaximum:4];
    if (![mine isEqualToString:to] && h[mine].doubleValue >= 0.15) return mine;
    NSString *best = nil;
    for (NSString *k in h) if (h[k].doubleValue > 0.2 && h[k].doubleValue > h[best ?: @""].doubleValue) best = k;
    if ([AZABase(best) isEqualToString:to] && h[best].doubleValue < 0.85) {       // dudoso: el segundo más probable
        NSString *next = nil;
        for (NSString *k in h) if (![k isEqualToString:best] && h[k].doubleValue > 0.1 && h[k].doubleValue > h[next ?: @""].doubleValue) next = k;
        best = next;
    }
    return best;
}

#pragma mark - La barra de escribir

static id AZABar(UIView *v) {
    Class c = objc_getClass("WAChatBar");
    for (UIResponder *r = v; r; r = r.nextResponder) if (c && [r isKindOfClass:c]) return r;
    return nil;
}
static id AZARich(id bar) { return [bar respondsToSelector:@selector(richText)] ? [bar richText] : nil; }
static NSString *AZAPlain(id rich) {
    NSString *s = [rich respondsToSelector:@selector(string)] ? [(NSAttributedString *)rich string] : nil;
    return [s isKindOfClass:NSString.class] ? s : @"";
}
static UIViewController *AZAHost(UIView *v) {
    for (UIResponder *r = v; r; r = r.nextResponder)
        if ([r isKindOfClass:UIViewController.class] && ((UIViewController *)r).viewIfLoaded.window) return (UIViewController *)r;
    return v.window.rootViewController;
}

static char kBefore, kAfter, kWait, kTheirs, kOurs;               // en la barra: original, traducido; en el botón: esperando, menú de WhatsApp, menú nuestro

static void AZAPut(id bar, id rich) {
    [bar setRichText:rich];
}
static void AZABusy(UIButton *b, BOOL on) {
    UIActivityIndicatorView *s = objc_getAssociatedObject(b, &kWait);
    [s removeFromSuperview];
    if (on) {
        s = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        s.color = UIColor.whiteColor;
        s.backgroundColor = [AZATheme accent];
        s.frame = b.bounds; s.layer.cornerRadius = MIN(b.bounds.size.width, b.bounds.size.height) / 2; s.clipsToBounds = YES;
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [b addSubview:s];
        [s startAnimating];
    }
    objc_setAssociatedObject(b, &kWait, on ? s : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void AZAUndo(id bar) {
    id before = objc_getAssociatedObject(bar, &kBefore);
    if (!before) return;
    AZAPut(bar, before);
    objc_setAssociatedObject(bar, &kBefore, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, &kAfter, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void AZATranslateTo(UIButton *b, NSArray<NSString *> *lang) {
    id bar = AZABar(b), rich = AZARich(bar);
    NSString *text = AZAPlain(rich), *to = lang[0], *name = AZALangName(to);
    Class eng = objc_getClass("AZATranslateBridge"), make = objc_getClass("WARichText");
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length || objc_getAssociatedObject(b, &kWait)) return;
    if (![eng available]) {
        AZAToast(@"globe", T(@"Necesita iOS 18 o más", @"Needs iOS 18 or later"), T(@"El traductor es el del iPhone, y Apple lo dio a las apps desde iOS 18.", @"It uses the iPhone's own translator, which Apple opened to apps in iOS 18."), nil);
        return;
    }
    // Si ya se había traducido esto, se parte del original: traducir una traducción la empeora
    id from = rich;
    NSString *was = objc_getAssociatedObject(bar, &kAfter);
    if ([was isEqualToString:text] && objc_getAssociatedObject(bar, &kBefore)) from = objc_getAssociatedObject(bar, &kBefore);
    NSString *say = AZAPlain(from), *source = AZASource(say, to);
    if ([AZABase(source) isEqualToString:AZABase(to)]) {
        if (from != rich) AZAUndo(bar);                            // pidió volver al idioma en que lo escribió
        else AZAToast(@"globe", [NSString stringWithFormat:T(@"Ya está en %@", @"It's already in %@"), name], nil, nil);
        return;
    }
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableArray *recent = [([d stringArrayForKey:@"aza_tr_recent"] ?: @[]) mutableCopy];
    [recent removeObject:to]; [recent insertObject:to atIndex:0];
    while (recent.count > 3) [recent removeLastObject];
    [d setObject:recent forKey:@"aza_tr_recent"];

    AZABusy(b, YES);
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    __weak UIButton *wb = b;
    __weak id wbar = bar;
    [eng translate:say from:source to:to in:AZAHost(b) done:^(NSString *out, NSString *bad) {
        AZALog(@"🌐 %@ → %@: %@ (%.1f s)", source ?: @"?", to, out.length ? @"bien" : bad ?: @"vacío", CFAbsoluteTimeGetCurrent() - t0);
        if (wb) AZABusy(wb, NO);
        id bar = wbar;
        if (!bar) return;
        if (!out.length) {
            NSString *low = bad.lowercaseString ?: @"";
            if ([low containsString:@"cancel"]) return;            // no quiso descargar el idioma
            BOOL no = [low containsString:@"unsupported"];
            AZAToast(@"exclamationmark.bubble", no ? [NSString stringWithFormat:T(@"El iPhone no traduce esto a %@", @"The iPhone can't translate this to %@"), name] : T(@"No se pudo traducir", @"Couldn't translate"),
                     no ? nil : T(@"Prueba otra vez. Si falta el idioma, el iPhone te pregunta si lo descargas.", @"Try again. If the language is missing, the iPhone asks to download it."), nil);
            return;
        }
        if (![AZAPlain(AZARich(bar)) isEqualToString:text]) {      // siguió escribiendo o ya lo envió
            AZAToast(@"globe", T(@"El texto cambió", @"The text changed"), T(@"No lo toqué. Vuelve a mantener presionado enviar.", @"I left it alone. Hold send again."), nil);
            return;
        }
        AZAPut(bar, [[make alloc] initWithString:out]);
        objc_setAssociatedObject(bar, &kBefore, from, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, &kAfter, AZAPlain(AZARich(bar)), OBJC_ASSOCIATION_COPY_NONATOMIC);
        AZAToast(@"globe", [NSString stringWithFormat:T(@"Traducido a %@", @"Translated to %@"), name], T(@"Revísalo y envíalo. Toca aquí para volver al original.", @"Check it and send. Tap here to go back to the original."), ^{
            if (wbar && [AZAPlain(AZARich(wbar)) isEqualToString:objc_getAssociatedObject(wbar, &kAfter)]) AZAUndo(wbar);
        });
    }];
}

#pragma mark - El menú

static NSArray<UIMenuElement *> *AZAMenuItems(UIButton *b) {
    id bar = AZABar(b);
    __weak UIButton *wb = b;
    UIAction *(^one)(NSArray *) = ^(NSArray<NSString *> *l) {
        return [UIAction actionWithTitle:[NSString stringWithFormat:@"%@  %@", l[1], T(l[2], l[3])] image:nil identifier:nil handler:^(UIAction *a) { if (wb) AZATranslateTo(wb, l); }];
    };
    NSArray<NSString *> *recent = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"aza_tr_recent"] ?: @[];
    NSMutableArray *top = [NSMutableArray array], *more = [NSMutableArray array];
    for (NSString *code in recent) for (NSArray *l in AZALangs()) if ([l[0] isEqual:code]) [top addObject:one(l)];
    for (NSArray *l in AZALangs()) if (![recent containsObject:l[0]]) [(top.count < 6 ? top : more) addObject:one(l)];
    [top addObject:[UIMenu menuWithTitle:T(@"Más idiomas", @"More languages") image:[UIImage systemImageNamed:@"globe"] identifier:nil options:0 children:more]];
    NSMutableArray *all = [NSMutableArray arrayWithObject:[UIMenu menuWithTitle:T(@"Traducir a", @"Translate to") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:top]];
    if (bar && [AZAPlain(AZARich(bar)) isEqualToString:objc_getAssociatedObject(bar, &kAfter)] && objc_getAssociatedObject(bar, &kBefore)) {
        __weak id wbar = bar;
        [all insertObject:[UIAction actionWithTitle:T(@"Volver al original", @"Back to original") image:[UIImage systemImageNamed:@"arrow.uturn.backward"] identifier:nil handler:^(UIAction *a) { if (wbar) AZAUndo(wbar); }] atIndex:0];
    }
    void (^theirs)(void) = objc_getAssociatedObject(b, &kTheirs);
    if (theirs) [all addObject:[UIAction actionWithTitle:T(@"Programar mensaje y más", @"Schedule message and more") image:[UIImage systemImageNamed:@"calendar.badge.clock"] identifier:nil handler:^(UIAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (wb.window) theirs(); });      // que se cierre este menú
    }]];
    return all;
}

static NSHashTable<UIButton *> *gButtons;
static void AZASetMenu(UIButton *b, BOOL on) {
    objc_setAssociatedObject(b, &kOurs, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (@available(iOS 15.0, *)) {
        b.menu = on ? [UIMenu menuWithTitle:@"" children:@[[UIDeferredMenuElement elementWithUncachedProvider:({
            __weak UIButton *wb = b;
            ^(void (^give)(NSArray<UIMenuElement *> *)) { give(wb ? AZAMenuItems(wb) : @[]); };
        })]]] : nil;
        b.showsMenuAsPrimaryAction = NO;
    }
    if ([b respondsToSelector:@selector(longPressGestureRecognizer)]) [b longPressGestureRecognizer].enabled = !on;
    if (on) [gButtons addObject:b]; else [gButtons removeObject:b];
}
static BOOL AZAIsSend(UIButton *b) {
    static NSString *const kID = @"ChatBar_SendButton";
    id bar = AZABar(b);
    if (!bar) return NO;
    if ([b.accessibilityIdentifier isEqualToString:kID]) return YES;
    if ([b respondsToSelector:@selector(analyticsIdentifier)] && [[b analyticsIdentifier] isEqual:kID]) return YES;
    id c = [bar respondsToSelector:@selector(composerView)] ? [bar composerView] : nil;
    return [c respondsToSelector:@selector(sendButton)] && [c sendButton] == b;
}

static void (*oLayout)(UIButton *, SEL);
static void nLayout(UIButton *self, SEL _cmd) {
    oLayout(self, _cmd);
    if (objc_getAssociatedObject(self, &kOurs) || !AZAPrefOn(@"translator") || !self.window || !AZAIsSend(self)) return;
    AZASetMenu(self, YES);
    static BOOL told;
    if (!told) { told = YES; AZALog(@"🌐 traductor puesto en enviar%@", objc_getAssociatedObject(self, &kTheirs) ? @" (WhatsApp también tiene menú ahí)" : @""); }
}
static void (*oLong)(UIButton *, SEL, void (^)(void), double);
static void nLong(UIButton *self, SEL _cmd, void (^go)(void), double wait) {
    oLong(self, _cmd, go, wait);
    objc_setAssociatedObject(self, &kTheirs, go, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (objc_getAssociatedObject(self, &kOurs)) [self longPressGestureRecognizer].enabled = NO;
}

static BOOL AZATranslatorLoad(void) {
    static BOOL done;
    if (done) return YES;
    Class c = objc_getClass("WAInputBarRoundButton"), bar = objc_getClass("WAChatBar");
    Method l = class_getInstanceMethod(c, @selector(layoutSubviews)), p = class_getInstanceMethod(c, NSSelectorFromString(@"setLongPressAction:pressDuration:"));
    if (!c || !p || ![c isSubclassOfClass:UIButton.class] || strcmp(method_getTypeEncoding(p) ?: "", "v32@0:8@?16d24")
        || ![bar instancesRespondToSelector:@selector(richText)] || ![bar instancesRespondToSelector:@selector(setRichText:)] || ![objc_getClass("WARichText") instancesRespondToSelector:@selector(initWithString:)]) return NO;
    done = YES;
    gButtons = [NSHashTable weakObjectsHashTable];
    oLayout = (void *)method_getImplementation(l);
    if (!class_addMethod(c, @selector(layoutSubviews), (IMP)nLayout, method_getTypeEncoding(l))) method_setImplementation(l, (IMP)nLayout);
    oLong = (void *)method_getImplementation(p);
    method_setImplementation(p, (IMP)nLong);
    [NSNotificationCenter.defaultCenter addObserverForName:kAZAPrefChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"translator"] && !AZAPrefOn(@"translator")) for (UIButton *b in gButtons.allObjects) AZASetMenu(b, NO);
    }];
    return YES;
}
__attribute__((constructor)) static void AZATranslatorStart(void) {
    if (AZATranslatorLoad()) return;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!AZATranslatorLoad()) AZALog(@"🌐 traductor: esta versión de WhatsApp es distinta");
    }];
}
