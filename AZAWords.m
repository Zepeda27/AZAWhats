#import "AZAWords.h"
#import <objc/runtime.h>
#import "AZAAlerts.h"
#import "AZACards.h"
#import "AZAChats.h"
#import "AZAGuest.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Palabras clave en grupos silenciados (keywords)
// WhatsApp avisa a su centro de notificaciones de cada mensaje que recibe, esté o no silenciado
// el grupo. Ahí se mira el texto; si trae una de las palabras, sale un aviso nuestro.
// Funciona mientras WhatsApp está despierto (abierto o recién dejado): dormido no recibe nada.
// Las palabras y los mensajes no salen del teléfono.
// (nombres revisados en WhatsApp 26.49.75)
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *const kWords = @"aza_keywords", *const kAlert = @"aza.word.";

@interface NSObject (AZAWords)
- (id)mutableChatSession;
- (id)mutableGroupMember;
- (id)mutableMediaItem;
- (id)userJID;
- (NSDate *)muteDate;
- (BOOL)isLocked;
- (BOOL)isGroupChat;
- (BOOL)isFromMe;
- (BOOL)isStatusMessage;
- (int)messageType;
@end

NSArray<NSString *> *AZAWordList(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (id w in [NSUserDefaults.standardUserDefaults arrayForKey:kWords]) if ([w isKindOfClass:NSString.class] && [w length]) [a addObject:w];
    return a;
}

#pragma mark - Buscar

// " hola que tal ": sin mayúsculas, tildes ni signos, con un espacio a cada lado de cada palabra
static NSString *AZASpaced(NSString *s) {
    s = [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    NSMutableString *o = [NSMutableString stringWithString:@" "];
    for (NSString *p in [s componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) if (p.length) { [o appendString:p]; [o appendString:@" "]; }
    return o;
}
NSString *AZAWordIn(NSString *text, NSArray<NSString *> *words) {
    if (!text.length || !words.count) return nil;
    NSString *all = AZASpaced(text);
    for (NSString *w in words) {
        NSString *k = AZASpaced(w);
        BOOL loose = k.length < 2 || [w rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0x2E80, 0xD000 - 0x2E80)]].location != NSNotFound;   // un emoji, o idiomas que no separan con espacios
        if (loose ? [text rangeOfString:w options:NSCaseInsensitiveSearch].location != NSNotFound : [all containsString:k]) return w;
    }
    return nil;
}

#pragma mark - Al llegar un mensaje

static NSString *AZASaid(id m) {
    SEL t = NSSelectorFromString(@"text");
    id s = [m respondsToSelector:t] && [m methodSignatureForSelector:t].methodReturnType[0] == '@' ? [(UILabel *)m text] : nil;
    id media = [m respondsToSelector:@selector(mutableMediaItem)] ? [m mutableMediaItem] : nil;       // lo escrito debajo de una foto
    id under = [media respondsToSelector:@selector(title)] ? [(UIViewController *)media title] : nil;
    NSMutableArray *p = [NSMutableArray array];
    for (id x in @[s ?: @"", under ?: @""]) if ([x isKindOfClass:NSString.class] && [x length] && ![p containsObject:x]) [p addObject:x];
    return [p componentsJoinedByString:@"\n"];
}
static void AZALook(NSDictionary *info) {
    if (!AZAPrefOn(@"keywords")) return;
    NSArray *words = AZAWordList();
    id m = info[@"message"];
    if (!words.count || !m || [info[@"isAddOnUpdate"] boolValue] || [info[@"WATransactionIsMessageEdit"] boolValue]) return;
    #define YESTO(o, s) ([o respondsToSelector:@selector(s)] && [o s])
    if (![m respondsToSelector:@selector(isFromMe)] || [m isFromMe] || YESTO(m, isStatusMessage)) return;
    int type = [m respondsToSelector:@selector(messageType)] ? [m messageType] : 0;
    if (type == 6 || type == 10 || type == 14) return;                    // avisos del grupo, del sistema y borrados
    id chat = [m respondsToSelector:@selector(mutableChatSession)] ? [m mutableChatSession] : nil;
    if (!YESTO(chat, isGroupChat) || YESTO(chat, isLocked) || ![chat respondsToSelector:@selector(muteDate)]) return;
    #undef YESTO
    NSDate *until = [chat muteDate];
    if (![until isKindOfClass:NSDate.class] || until.timeIntervalSinceNow <= 0) return;       // sin silenciar ya avisa WhatsApp
    NSString *text = AZASaid(m), *word = AZAWordIn(text, words);
    if (!word) return;
    NSString *jid = AZAJidText(chat), *name = [chat respondsToSelector:@selector(displayName)] ? [(id)chat displayName] : nil;
    id member = [m respondsToSelector:@selector(mutableGroupMember)] ? [m mutableGroupMember] : nil;
    NSString *who = [member respondsToSelector:@selector(userJID)] ? AZAJidText([member userJID]) : nil;
    if (!jid.length) return;
    void (^tell)(void) = ^{
        NSString *seen = nil;
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive && (AZAGuestOn() || (AZAChatOnScreen(&seen) && [seen isEqual:jid]))) return;   // ya lo está viendo
        static NSMutableDictionary<NSString *, NSDate *> *last;
        if (!last) last = [NSMutableDictionary dictionary];
        if (last[jid] && -last[jid].timeIntervalSinceNow < 15) return;     // un aviso por grupo cada rato, no uno por mensaje
        last[jid] = NSDate.date;
        NSString *from = nil;
        if (who) for (AZAChat *c in AZAChatList()) if (!c.group && ([c.jid isEqual:who] || [c.other isEqual:who])) { from = c.name; break; }
        NSString *body = AZAPrefOn(@"hide_notif_content") ? T(@"Toca para ver el mensaje.", @"Tap to see the message.") : text.length > 200 ? [[text substringToIndex:200] stringByAppendingString:@"…"] : text;
        if (from.length) body = [NSString stringWithFormat:@"%@: %@", from, body];
        AZARemind([kAlert stringByAppendingString:jid], [NSString stringWithFormat:T(@"\"%@\" en %@", @"\"%@\" in %@"), word, [name isKindOfClass:NSString.class] && name.length ? name : T(@"un grupo", @"a group")],
                  body, NSDate.date, @{ @"jid": jid });
        AZALog(@"🔔 palabra clave: aviso");
    };
    if (NSThread.isMainThread) tell(); else dispatch_async(dispatch_get_main_queue(), tell);
}

static void (*oGot)(id, SEL, NSNotification *);
static void nGot(id self, SEL _cmd, NSNotification *n) {
    oGot(self, _cmd, n);
    @try { if ([n isKindOfClass:NSNotification.class]) AZALook(n.userInfo); }
    @catch (NSException *e) { AZALog(@"🔔 palabra clave: %@", e.name); }
}
__attribute__((constructor)) static void AZAWordsLoad(void) {
    Class c = objc_getClass("WAMessageNotificationCenter");
    SEL s = NSSelectorFromString(@"transactionDidReceiveMessageNotification:");
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", "v24@0:8@16")) { AZALog(@"🔔 palabras clave: esta versión de WhatsApp es distinta"); return; }
    oGot = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)nGot);
    AZAOnAlert(kAlert, ^(NSDictionary *info) { AZAOpenChat(info[@"jid"], nil, nil); });
}

#pragma mark - Pantalla

@implementation AZAWordsController { NSMutableArray<NSString *> *_words; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Palabras clave", @"Keywords");
    self.view.backgroundColor = [AZATheme background];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    _words = [AZAWordList() mutableCopy];
}
- (void)keep {
    [NSUserDefaults.standardUserDefaults setObject:_words forKey:kWords];
    [self.tableView reloadData];
}
- (void)add {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:T(@"¿Qué palabra?", @"Which word?") message:T(@"Tu nombre, \"reunión\", \"pago\"… También puede ser una frase.", @"Your name, \"meeting\", \"payment\"… It can be a phrase too.") preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.autocapitalizationType = UITextAutocapitalizationTypeNone; f.returnKeyType = UIReturnKeyDone; }];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Agregar", @"Add") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *w = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!w.length || w.length > 80) return;
        for (NSString *o in self->_words) if ([o caseInsensitiveCompare:w] == NSOrderedSame) return;
        [self->_words insertObject:w atIndex:0];
        [self keep];
        if (AZAPrefSet(@"keywords")) return;                               // agregar la primera la prende
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"keywords"];
        [NSNotificationCenter.defaultCenter postNotificationName:kAZAPrefChanged object:@"keywords"];
        AZAAskAlerts(^(BOOL ok) { if (!ok) AZAToast(@"bell.slash", T(@"Faltan las notificaciones", @"Notifications are off"), T(@"Dale permiso a WhatsApp en Ajustes para que pueda avisarte.", @"Allow them for WhatsApp in Settings so it can alert you."), nil); });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, _words.count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_words.count) return AZACardTitle(T(@"Entérate sin quitar el silencio", @"Know without unmuting"),
        T(@"Toca + y escribe una palabra. Si alguien la dice en un grupo silenciado, te aviso.", @"Tap + and type a word. If someone says it in a muted group, I'll alert you."));
    UIButton *del = [UIButton buttonWithType:UIButtonTypeSystem];
    [del setImage:[UIImage systemImageNamed:@"trash"] forState:UIControlStateNormal];
    del.tintColor = UIColor.secondaryLabelColor;
    del.tag = ip.row;
    del.accessibilityLabel = T(@"Quitar", @"Remove");
    [del.widthAnchor constraintEqualToConstant:36].active = YES;
    [del addTarget:self action:@selector(drop:) forControlEvents:UIControlEventTouchUpInside];
    UITableViewCell *c = AZACardRow(@"text.magnifyingglass", [AZATheme accent], _words[ip.row], UIColor.labelColor, nil, nil, @[del]);
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip { [t deselectRowAtIndexPath:ip animated:YES]; if (!_words.count) [self add]; }
- (void)drop:(UIButton *)b { if (b.tag < (NSInteger)_words.count) { [_words removeObjectAtIndex:b.tag]; [self keep]; } }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"No importan las mayúsculas ni las tildes, y busca la palabra completa: \"pago\" no salta con \"pagos\". Avisa mientras WhatsApp está abierto o recién lo dejaste. Al tocar el aviso se abre el grupo.",
             @"Capitals and accents don't matter, and it looks for the whole word. It alerts while WhatsApp is open or you just left it. Tapping the alert opens the group.");
}
@end
