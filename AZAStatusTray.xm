#import <UIKit/UIKit.h>
#import <CoreData/CoreData.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZALog.h"
#import "AZATheme.h"
#import "AZABackup.h"
#import "AZAPins.h"

// =====================================================================
// AZAWhats — Estados arriba en Chats (status_tray)
//
// Panel propio, debajo del buscador y encima de los filtros (Todos, No leídos…):
// tarjetas con la vista previa del estado, la foto con aro y el nombre.
// La fila que trae WhatsApp no sirve para esto: la decide su servidor y va
// arriba del buscador. Aquí solo se usan sus DATOS y su VISOR.
// (puntos revisados en WhatsApp 26.49.75)
//
//   Lugar:  fila de filtros de WAChatListViewController (sección 3, fila 0):
//           se hace más alta y el panel va en el espacio nuevo de arriba.
//           Esa fila se mide sola (UITableViewAutomaticDimension) a partir de sus
//           restricciones. Los filtros llenan todo el alto y quedan centrados, así
//           que NO basta mover contentView: el hueco se suma a su restricción de
//           arriba (topConstraint) y la fila crece sola.
//           En ese mismo hueco va la fila de chats fijos (AZAPins.m), debajo del panel.
//   Datos:  userContext.statusStorage  -> WAStatusInfoModel por contacto
//   Abrir:  statusViewerViewControllerProvider (el visor normal de WhatsApp)
// =====================================================================

@protocol AZAInfo                     // WAStatusInfoModel
- (id)chatJID;
- (int)totalCount;
- (int)unreadCount;
- (id)lastStatus;
- (BOOL)isMuted;
- (NSDate *)lastMessageDate;
@end
@protocol AZAStatusItem               // WAStatusModel
- (NSString *)uniqueKey;
- (NSString *)text;
- (NSString *)title;
- (UIColor *)backgroundColor;
- (NSString *)mediaPath;
- (NSString *)highResThumbnailPath;
- (NSString *)xmppThumbnailPath;
- (NSData *)xmppThumbnailData;
@end
@protocol AZAPhotoItem
- (UIImage *)image;
@end
@interface NSObject (AZAStories)
- (id)userContext;
- (id)statusStorage;
- (id)fetcher;
- (id)outgoingStatusInfoModel;
- (BOOL)isStatusDBReadEnabled;
- (BOOL)isStatusDBLoaded;
- (id)statusDatabase;
- (id)initWithDelegate:(id)d;
- (NSArray *)fetchAllStatusInfoChatJIDsWithError:(NSError **)e;
- (id)fetchStatusInfoForSenderUserJID:(id)jid error:(NSError **)e;
+ (id)ifValidWithStringRepresentation:(NSString *)s;
- (NSString *)stringRepresentation;
- (id)userJIDIfUserOrIncomingStatusJID;
- (id)chatStorage;
- (id)managedObjectContext;
- (NSPredicate *)predicateForRecentIncomingStatusChatSessions;
+ (NSArray *)convertToStatusInfoChatSessionItems:(NSArray *)a;
- (id)statusContactNameFetcherObjc;
- (NSString *)fetchDisplayNameFor:(id)info;
- (id)profilePictureManager;
- (id)profilePictureJID;
- (id)loadCachedProfilePictureThumbnailForIdentifierProviding:(id)jid;
- (id)accountProvider;
- (id)selfUserJID;
- (NSURL *)containerURL;
- (id)statusViewerViewControllerProvider;
- (UIViewController *)newStatusViewerViewControllerWithStatus:(id)s initialStatusInfo:(id)info statusInfoItems:(NSArray *)items
    chainedStatusInfoItems:(NSArray *)chained autoAdvanceChatSession:(BOOL)adv from:(NSUInteger)from delegate:(id)d;
- (UIViewController *)newStatusViewerViewControllerWithStatus:(id)s initialStatusInfo:(id)info statusInfoItems:(NSArray *)items
    chainedStatusInfoItems:(NSArray *)chained autoAdvanceChatSession:(BOOL)adv from:(NSUInteger)from disableAds:(BOOL)noAds delegate:(id)d;
- (id)chatNavigationFactory;
- (UIViewController *)createWithRootViewController:(UIViewController *)vc;
- (void)selectUpdatesTabAndPerform:(dispatch_block_t)b;
- (void)presentStatusComposerWithEntryPoint:(NSInteger)e;
- (void)reloadFiltersRowIfPresent;
- (NSIndexPath *)indexPathForFiltersRow;
@end

#define OK(o, s) [(id)(o) respondsToSelector:@selector(s)]

static const CGFloat kCardW = 84, kCardH = 130, kPad = 9;
static NSString *const kFold = @"status_tray_folded";

static BOOL AZAFolded(void) { return [NSUserDefaults.standardUserDefaults boolForKey:kFold]; }
static BOOL AZATrayOn(void) { return AZAPrefOn(@"status_tray") && !AZAPrefOn(@"status_tray_top"); }
static CGFloat AZAPanelH(void) { return AZAFolded() ? 40 : kCardH + 2 * kPad; }
static BOOL AZARowOn(void) { return AZATrayOn() || AZAPinsOn(); }
static CGFloat AZAExtra(void) { return (AZATrayOn() ? AZAPanelH() + 8 : 0) + (AZAPinsOn() ? AZAPinsHeight() + 6 : 0); }      // panel: 4 arriba, 4 abajo

static UIColor *AZAInk(CGFloat dark, CGFloat light) {               // blanco en oscuro, negro en claro
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:1 alpha:dark] : [UIColor colorWithWhite:0 alpha:light];
    }];
}

#pragma mark - Seguro contra cierres

// Si WhatsApp se cierra dos veces seguidas al mostrar esto, se apaga solo.
static NSString *const kBoot = @"aza_tray_boot";
static void AZABootOK(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([d integerForKey:kBoot]) [d setInteger:0 forKey:kBoot];
}
static void AZABootMark(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:[d integerForKey:kBoot] + 1 forKey:kBoot];
    [d synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZABootOK(); });
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil
        queue:nil usingBlock:^(NSNotification *n) { AZABootOK(); }];
}

#pragma mark - Datos

@interface AZAStory : NSObject
@property (nonatomic, strong) id info;
@property (nonatomic, copy) NSString *who, *key, *name, *words, *file;
@property (nonatomic, strong) NSData *small;
@property (nonatomic, strong) UIImage *pic, *face;
@property (nonatomic, strong) UIColor *back;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) BOOL mine, fresh, empty;
@end
@implementation AZAStory
@end

static NSArray<AZAStory *> *gStories;                               // la primera es la mía
static NSCache<NSString *, UIImage *> *gPics;
static BOOL gBusy = NO;
static NSHashTable *gBars;
static void AZAShow(void);
static void AZALoad(id ctx);

static NSString *AZAFile(NSString *p) {                             // WhatsApp guarda rutas relativas
    if (![p isKindOfClass:NSString.class] || !p.length) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:p]) return p;
    static NSString *root;
    if (!root) { id m = [AZABackup manager]; root = OK(m, containerURL) ? [[m containerURL] path] : nil; }
    if (!root) return nil;
    for (NSString *base in @[@"Message", @"", @"Status"]) {
        NSString *f = [[root stringByAppendingPathComponent:base] stringByAppendingPathComponent:p];
        if ([fm fileExistsAtPath:f]) return f;
    }
    return nil;
}
static BOOL AZAIsPicture(NSString *p) {
    return p && [@[@"jpg", @"jpeg", @"png", @"webp", @"heic", @"thumb"] containsObject:p.pathExtension.lowercaseString];
}
static UIImage *AZAShrink(UIImage *i) {                             // a tamaño de tarjeta, recortada al centro
    if (!i || i.size.width < 1 || i.size.height < 1) return nil;
    CGSize box = CGSizeMake(kCardW, kCardH);
    CGFloat k = MAX(box.width / i.size.width, box.height / i.size.height);
    CGSize s = CGSizeMake(i.size.width * k, i.size.height * k);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [i drawInRect:CGRectMake((box.width - s.width) / 2, (box.height - s.height) / 2, s.width, s.height)];
    }];
}

// Contactos con estados. Dos bases posibles según la cuenta: la nueva de estados o la de chats.
static NSArray *AZAInfosNew(id st) {
    NSMutableArray *out = [NSMutableArray array];
    id db = [st statusDatabase], f = [st fetcher];
    Class P = objc_getClass("WBQCQLStatusDatabaseStatusInfo_procedure"), J = objc_getClass("WAJID");
    if (!db || !f || ![P instancesRespondToSelector:@selector(fetchAllStatusInfoChatJIDsWithError:)]
        || !OK(f, fetchStatusInfoForSenderUserJID:error:)) return out;
    NSError *e = nil;
    NSArray *ids = [[[P alloc] initWithDelegate:db] fetchAllStatusInfoChatJIDsWithError:&e];
    int bad = 0;
    for (id x in ids) {                                             // ya vienen del más nuevo al más viejo
        if (out.count >= 60) break;
        NSString *s = [x isKindOfClass:NSString.class] ? x : OK(x, stringRepresentation) ? [x stringRepresentation] : nil;
        id j = s ? [J ifValidWithStringRepresentation:s] : nil;
        id u = OK(j, userJIDIfUserOrIncomingStatusJID) ? [j userJIDIfUserOrIncomingStatusJID] : nil;
        id info = nil;
        if (u) info = [f fetchStatusInfoForSenderUserJID:u error:&e];
        if (info) [out addObject:info]; else bad++;
    }
    AZALog(@"🟩 estados en Chats: base nueva, %lu contactos (%d sin datos)%@", (unsigned long)out.count, bad,
           ids ? @"" : [NSString stringWithFormat:@" error %@", e.localizedDescription]);
    return out;
}
static NSArray *AZAInfosOld(id ctx) {
    id cs = [ctx chatStorage];
    NSManagedObjectContext *moc = OK(cs, managedObjectContext) ? [cs managedObjectContext] : nil;
    Class Item = objc_getClass("WAStatusInfoChatSessionItem");
    if (!moc || !OK(cs, predicateForRecentIncomingStatusChatSessions) || !OK(Item, convertToStatusInfoChatSessionItems:)) return @[];
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"WAChatSession"];
    r.predicate = [cs predicateForRecentIncomingStatusChatSessions];
    r.fetchLimit = 60;
    NSError *e = nil;
    NSArray *a = [moc executeFetchRequest:r error:&e];
    AZALog(@"🟩 estados en Chats: base de chats, %lu contactos%@", (unsigned long)a.count,
           a ? @"" : [NSString stringWithFormat:@" error %@", e.localizedDescription]);
    return a.count ? [Item convertToStatusInfoChatSessionItems:a] : @[];
}

static AZAStory *AZAMake(id ctx, id<AZAInfo> info, BOOL mine) {
    AZAStory *s = [AZAStory new];
    s.info = info;
    s.mine = mine;
    s.empty = !info || [info totalCount] < 1;
    id jid = nil;
    if (mine) {
        s.who = @"yo";
        s.name = s.empty ? [AZATheme t:@"Añadir estado" en:@"Add status"] : [AZATheme t:@"Mi estado" en:@"My status"];
        id ap = OK(ctx, accountProvider) ? [ctx accountProvider] : nil;
        jid = OK(ap, selfUserJID) ? [ap selfUserJID] : nil;
    } else {
        id j = [info chatJID];
        jid = OK(j, userJIDIfUserOrIncomingStatusJID) ? [j userJIDIfUserOrIncomingStatusJID] : j;
        s.who = OK(j, stringRepresentation) ? [j stringRepresentation] : [NSString stringWithFormat:@"%p", info];
        id nf = OK(ctx, statusContactNameFetcherObjc) ? [ctx statusContactNameFetcherObjc] : nil;
        s.name = OK(nf, fetchDisplayNameFor:) ? [nf fetchDisplayNameFor:info] : nil;
        s.date = [info lastMessageDate];
        s.fresh = [info unreadCount] > 0;
    }
    id pm = OK(ctx, profilePictureManager) ? [ctx profilePictureManager] : nil;
    id pj = OK(jid, profilePictureJID) ? [jid profilePictureJID] : nil;
    if (pj && OK(pm, loadCachedProfilePictureThumbnailForIdentifierProviding:)) {
        id<AZAPhotoItem> item = [pm loadCachedProfilePictureThumbnailForIdentifierProviding:pj];
        UIImage *im = OK(item, image) ? [item image] : nil;
        if ([im isKindOfClass:UIImage.class]) s.face = im;
    }
    id<AZAStatusItem> last = s.empty ? nil : [info lastStatus];
    if (last) {
        NSString *big = OK(last, mediaPath) ? [last mediaPath] : nil;
        NSString *f = AZAIsPicture(big) ? AZAFile(big) : nil;
        if (!f && OK(last, highResThumbnailPath)) f = AZAFile([last highResThumbnailPath]);
        if (!f && OK(last, xmppThumbnailPath)) f = AZAFile([last xmppThumbnailPath]);
        s.file = f;
        if (!f && OK(last, xmppThumbnailData)) s.small = [last xmppThumbnailData];
        NSString *t = OK(last, text) ? [last text] : nil;
        s.words = [t isKindOfClass:NSString.class] ? t : nil;
        UIColor *c = OK(last, backgroundColor) ? [last backgroundColor] : nil;
        s.back = [c isKindOfClass:UIColor.class] ? c : nil;
        s.key = OK(last, uniqueKey) ? [NSString stringWithFormat:@"%@", [last uniqueKey]] : s.who;
    }
    return s;
}

// infos -> tarjetas (principal) -> imágenes (segundo plano) -> pantalla
static void AZABuild(id ctx, id mine, NSArray *infos) {
    NSMutableArray<AZAStory *> *all = [NSMutableArray array];
    NSDate *day = [NSDate dateWithTimeIntervalSinceNow:-24 * 3600];
    @try {
        for (id<AZAInfo> i in infos) {
            if ([i isMuted] || [i totalCount] < 1 || ![i lastStatus]) continue;
            NSDate *d = [i lastMessageDate];
            if ([d isKindOfClass:NSDate.class] && [d compare:day] == NSOrderedAscending) continue;
            [all addObject:AZAMake(ctx, i, NO)];
        }
        [all sortUsingComparator:^NSComparisonResult(AZAStory *a, AZAStory *b) {
            if (a.fresh != b.fresh) return a.fresh ? NSOrderedAscending : NSOrderedDescending;
            return [b.date ?: NSDate.distantPast compare:a.date ?: NSDate.distantPast];
        }];
        if (all.count > 40) [all removeObjectsInRange:NSMakeRange(40, all.count - 40)];
        [all insertObject:AZAMake(ctx, mine, YES) atIndex:0];
    } @catch (NSException *e) {
        AZALog(@"🟩 estados en Chats: %@ %@", e.name, e.reason);
        gBusy = NO;
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int pics = 0;
        for (AZAStory *s in all) {
            if (!s.file && !s.small) continue;
            NSString *k = [NSString stringWithFormat:@"%@|%@", s.key, s.file.lastPathComponent ?: @"d"];
            s.pic = [gPics objectForKey:k];
            if (!s.pic) {
                s.pic = AZAShrink(s.file ? [UIImage imageWithContentsOfFile:s.file] : [UIImage imageWithData:s.small]);
                if (s.pic) [gPics setObject:s.pic forKey:k];
            }
            if (s.pic) pics++;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            static NSString *lastLine;
            NSString *line = [NSString stringWithFormat:@"%lu tarjetas, %d con imagen", (unsigned long)all.count, pics];
            if (![line isEqualToString:lastLine]) { lastLine = line; AZALog(@"🟩 estados en Chats: %@", line); }
            gBusy = NO;
            gStories = all;
            AZAShow();
            // Las fotos de perfil cargan aparte: volver a mirar un par de veces
            static int again = 0;
            BOOL miss = NO;
            for (AZAStory *s in all) miss = miss || !s.face;
            if (miss && again < 3) {
                again++;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ AZALoad(ctx); });
            }
        });
    });
}

static void AZALoad(id ctx) {
    if (gBusy || !ctx || !AZATrayOn()) return;
    id st = OK(ctx, statusStorage) ? [ctx statusStorage] : nil;
    if (!OK(st, fetcher)) { AZALog(@"🟩 estados en Chats: sin acceso a los estados"); return; }
    BOOL neu = OK(st, isStatusDBReadEnabled) && [st isStatusDBReadEnabled];
    if (neu && OK(st, isStatusDBLoaded) && ![st isStatusDBLoaded]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ AZALoad(ctx); });
        return;
    }
    gBusy = YES;
    if (neu) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSArray *a = @[];
            id mine = nil;
            @try {
                a = AZAInfosNew(st);
                id f = [st fetcher];
                mine = OK(f, outgoingStatusInfoModel) ? [f outgoingStatusInfoModel] : nil;
            } @catch (NSException *e) { AZALog(@"🟩 estados en Chats: %@ %@", e.name, e.reason); }
            dispatch_async(dispatch_get_main_queue(), ^{
                NSArray *b = a;
                if (!b.count) @try { b = AZAInfosOld(ctx); } @catch (__unused NSException *e) {}
                AZABuild(ctx, mine, b);
            });
        });
        return;
    }
    NSArray *a = @[];
    id mine = nil;
    @try {
        a = AZAInfosOld(ctx);
        id f = [st fetcher];
        mine = OK(f, outgoingStatusInfoModel) ? [f outgoingStatusInfoModel] : nil;
    } @catch (NSException *e) { AZALog(@"🟩 estados en Chats: %@ %@", e.name, e.reason); }
    AZABuild(ctx, mine, a);
}

#pragma mark - Tarjeta

@interface AZAStoryCard : UIControl
@property (nonatomic, strong) AZAStory *story;
@end
@implementation AZAStoryCard {
    UIImageView *_pic, *_face, *_plus;
    UIView *_ring;
    UILabel *_name, *_words;
    CAGradientLayer *_shade;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.layer.cornerRadius = 14;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1.2;
    self.clipsToBounds = YES;
    _pic = [[UIImageView alloc] initWithFrame:self.bounds];
    _pic.contentMode = UIViewContentModeScaleAspectFill;
    _pic.clipsToBounds = YES;
    [self addSubview:_pic];
    _words = [UILabel new];
    _words.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _words.textColor = UIColor.whiteColor;
    _words.textAlignment = NSTextAlignmentCenter;
    _words.numberOfLines = 4;
    [self addSubview:_words];
    _shade = [CAGradientLayer layer];
    _shade.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.7].CGColor];
    [self.layer addSublayer:_shade];
    _ring = [UIView new];
    _ring.layer.borderWidth = 2;
    _ring.backgroundColor = UIColor.clearColor;
    _face = [UIImageView new];
    _face.contentMode = UIViewContentModeScaleAspectFill;
    _face.clipsToBounds = YES;
    _face.tintColor = UIColor.whiteColor;
    [_ring addSubview:_face];
    [self addSubview:_ring];
    _name = [UILabel new];
    _name.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _name.textColor = UIColor.whiteColor;
    _name.numberOfLines = 2;
    [self addSubview:_name];
    _plus = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"plus.circle.fill"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold]]];
    _plus.contentMode = UIViewContentModeCenter;
    [self addSubview:_plus];
    for (UIView *v in self.subviews) v.userInteractionEnabled = NO;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, a = 30;
    _pic.frame = self.bounds;
    _shade.frame = CGRectMake(0, h * 0.5, w, h * 0.5);
    _ring.frame = CGRectMake(6, 6, a, a);
    // la forma sigue la opción "Avatares cuadrados"
    BOOL sq = [NSUserDefaults.standardUserDefaults boolForKey:@"square_avatars"];
    _ring.layer.cornerRadius = sq ? a * 0.28 : a / 2;
    _face.frame = CGRectInset(_ring.bounds, 3, 3);
    _face.layer.cornerRadius = sq ? _face.bounds.size.width * 0.24 : _face.bounds.size.width / 2;
    _plus.frame = CGRectMake(w - 30, 8, 24, 24);
    CGFloat nh = MIN(30, [_name sizeThatFits:CGSizeMake(w - 14, 60)].height);
    _name.frame = CGRectMake(7, h - nh - 7, w - 14, nh);
    _words.frame = CGRectMake(6, 40, w - 12, MAX(0, h - nh - 52));
}
- (void)setStory:(AZAStory *)s {
    _story = s;
    _pic.image = s.pic;
    _words.hidden = s.pic || !s.words.length;
    _words.text = s.words;
    self.backgroundColor = s.back ?: (s.empty ? AZAInk(0.10, 0.18) : [UIColor colorWithRed:0.16 green:0.24 blue:0.27 alpha:1]);
    _name.text = s.name ?: @"";
    _face.image = s.face ?: [UIImage systemImageNamed:@"person.crop.circle.fill"];
    _plus.hidden = !s.mine;
    _plus.tintColor = AZATheme.accent;
    UIColor *aro = s.fresh || (s.mine && !s.empty) ? AZATheme.accent : [UIColor colorWithWhite:1 alpha:0.55];
    _ring.layer.borderColor = aro.CGColor;
    _ring.layer.borderWidth = s.empty ? 0 : 2;
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.7].CGColor;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@%@", s.name ?: @"",
        s.fresh ? [AZATheme t:@", estado nuevo" en:@", new status"] : @""];
    [self setNeedsLayout];
}
- (void)setHighlighted:(BOOL)on {
    [super setHighlighted:on];
    [UIView animateWithDuration:0.15 animations:^{ self.transform = on ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity; }];
}
- (BOOL)onPlus:(CGPoint)p { return !_plus.hidden && CGRectContainsPoint(CGRectInset(_plus.frame, -8, -8), p); }
@end

#pragma mark - Panel

// WhatsApp siempre abre los estados con alguien encargado de cerrarlos (así lo hacen su fila de Chats
// y Novedades). Sin nadie, usa otro camino. Aquí se cierra una sola vez y nunca si ya está cerrado.
@interface AZACloser : NSObject
@end
@implementation AZACloser
+ (instancetype)shared { static AZACloser *x; static dispatch_once_t o; dispatch_once(&o, ^{ x = [self new]; }); return x; }
- (void)dismissStatusViewerViewController:(UIViewController *)shown presentingViewController:(UIViewController *)by withGesture:(id)g completion:(void (^)(void))done {
    UIViewController *from = shown.presentingViewController;
    if (!from || shown.isBeingDismissed) { if (done) done(); return; }
    [from dismissViewControllerAnimated:YES completion:done];
}
@end

@interface AZAStoryBar : UIView
@property (nonatomic, weak) UIViewController *host;
- (void)refresh;
@end
@implementation AZAStoryBar {
    UIScrollView *_scroll;
    NSMutableArray<AZAStoryCard *> *_cards;
    UIButton *_fold, *_again;
    UILabel *_title;
}
- (UIButton *)button:(NSString *)symbol action:(SEL)a label:(NSString *)l {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:symbol withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    b.tintColor = AZAInk(0.9, 0.7);
    b.backgroundColor = AZAInk(0.10, 0.06);
    b.layer.cornerRadius = 15;
    b.accessibilityLabel = l;
    [b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b];
    return b;
}
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _cards = [NSMutableArray array];
    self.backgroundColor = AZAInk(0.08, 0.04);
    self.layer.cornerRadius = 20;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1;
    self.clipsToBounds = YES;
    _scroll = [UIScrollView new];
    _scroll.showsHorizontalScrollIndicator = NO;
    _scroll.alwaysBounceHorizontal = YES;
    _scroll.scrollsToTop = NO;                          // que tocar la hora siga subiendo la lista
    [self addSubview:_scroll];
    _title = [UILabel new];
    _title.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    _title.textColor = AZAInk(0.92, 0.85);
    [self addSubview:_title];
    _fold = [self button:@"chevron.up" action:@selector(fold) label:[AZATheme t:@"Ocultar o mostrar estados" en:@"Hide or show statuses"]];
    _again = [self button:@"arrow.clockwise" action:@selector(again) label:[AZATheme t:@"Actualizar estados" en:@"Refresh statuses"]];
    [self border];
    return self;
}
- (void)border { self.layer.borderColor = [AZAInk(0.28, 0.12) resolvedColorWithTraitCollection:self.traitCollection].CGColor; }
- (void)traitCollectionDidChange:(UITraitCollection *)old { [super traitCollectionDidChange:old]; [self border]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    BOOL shut = AZAFolded();
    _scroll.hidden = _again.hidden = shut;
    _title.hidden = !shut;
    if (shut) {
        _fold.frame = CGRectMake(w - 35, (h - 30) / 2, 30, 30);
        _title.frame = CGRectMake(14, 0, w - 60, h);
        return;
    }
    _fold.frame = CGRectMake(w - 38, h / 2 - 35, 30, 30);
    _again.frame = CGRectMake(w - 38, h / 2 + 5, 30, 30);
    _scroll.frame = CGRectMake(0, 0, w - 44, h);
    CGFloat x = kPad;
    for (AZAStoryCard *c in _cards) {
        c.bounds = CGRectMake(0, 0, kCardW, kCardH);
        c.center = CGPointMake(x + kCardW / 2, h / 2);
        x += kCardW + 6;
    }
    _scroll.contentSize = CGSizeMake(x + kPad - 6, h);
}
- (void)refresh {
    NSArray<AZAStory *> *all = gStories;
    if (!all.count) {                                   // mientras carga: solo la mía
        AZAStory *s = [AZAStory new];
        s.mine = s.empty = YES;
        s.name = [AZATheme t:@"Añadir estado" en:@"Add status"];
        all = @[s];
    }
    while (_cards.count > all.count) { [_cards.lastObject removeFromSuperview]; [_cards removeLastObject]; }
    while (_cards.count < all.count) {
        AZAStoryCard *c = [[AZAStoryCard alloc] initWithFrame:CGRectMake(0, 0, kCardW, kCardH)];
        [c addTarget:self action:@selector(tap:event:) forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:c];
        [_cards addObject:c];
    }
    NSInteger fresh = 0;
    for (NSUInteger i = 0; i < all.count; i++) { _cards[i].story = all[i]; if (all[i].fresh) fresh++; }
    _title.text = fresh ? [NSString stringWithFormat:[AZATheme t:@"Estados · %ld nuevos" en:@"Status · %ld new"], (long)fresh]
                        : [AZATheme t:@"Estados" en:@"Status"];
    [_fold setImage:[UIImage systemImageNamed:AZAFolded() ? @"chevron.down" : @"chevron.up" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    [self setNeedsLayout];
}
- (id)ctx { return OK(self.host, userContext) ? [(id)self.host userContext] : nil; }
- (void)again {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation"];
    a.toValue = @(2 * M_PI);
    a.duration = 0.6;
    [_again.imageView.layer addAnimation:a forKey:@"giro"];
    AZALoad([self ctx]);
}
- (void)fold {
    [NSUserDefaults.standardUserDefaults setBool:!AZAFolded() forKey:kFold];
    [self refresh];
    if (OK(self.host, reloadFiltersRowIfPresent)) [(id)self.host reloadFiltersRowIfPresent];
    [self.superview setNeedsLayout];
}
- (void)compose {
    UITabBarController *tab = self.host.tabBarController;
    if (!OK(tab, selectUpdatesTabAndPerform:)) return;
    [(id)tab selectUpdatesTabAndPerform:^{
        UIViewController *v = tab.selectedViewController;
        if ([v isKindOfClass:UINavigationController.class]) v = ((UINavigationController *)v).viewControllers.firstObject;
        if (OK(v, presentStatusComposerWithEntryPoint:)) [(id)v presentStatusComposerWithEntryPoint:5];
    }];
}
- (void)tap:(AZAStoryCard *)card event:(UIEvent *)ev {
    AZAStory *s = card.story;
    CGPoint p = [ev.allTouches.anyObject locationInView:card];
    if (s.mine && (s.empty || [card onPlus:p])) { [self compose]; return; }
    id ctx = [self ctx], maker = OK(ctx, statusViewerViewControllerProvider) ? [ctx statusViewerViewControllerProvider] : nil;
    id nf = OK(ctx, chatNavigationFactory) ? [ctx chatNavigationFactory] : nil;
    if (!s.info || self.host.presentedViewController || !OK(nf, createWithRootViewController:)
        || !OK(maker, newStatusViewerViewControllerWithStatus:initialStatusInfo:statusInfoItems:chainedStatusInfoItems:autoAdvanceChatSession:from:delegate:)) return;
    NSMutableArray *list = [NSMutableArray array];
    if (s.mine) [list addObject:s.info];
    else for (AZAStory *o in gStories) if (!o.mine && o.info) [list addObject:o.info];
    if (![list containsObject:s.info]) [list insertObject:s.info atIndex:0];
    @try {
        // Origen 3 + avanzar solo = "estados en Chats": al acabar el último, WhatsApp intenta meter ahí un
        // anuncio que prepara su propia fila de Chats, no la nuestra. disableAds lo evita.
        UIViewController *v = OK(maker, newStatusViewerViewControllerWithStatus:initialStatusInfo:statusInfoItems:chainedStatusInfoItems:autoAdvanceChatSession:from:disableAds:delegate:)
            ? [maker newStatusViewerViewControllerWithStatus:nil initialStatusInfo:s.info statusInfoItems:list
                chainedStatusInfoItems:nil autoAdvanceChatSession:list.count > 1 from:3 disableAds:YES delegate:AZACloser.shared]
            : [maker newStatusViewerViewControllerWithStatus:nil initialStatusInfo:s.info statusInfoItems:@[s.info]
                chainedStatusInfoItems:nil autoAdvanceChatSession:NO from:3 delegate:AZACloser.shared];
        UIViewController *nav = v ? [nf createWithRootViewController:v] : nil;
        if (!nav) return;
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self.host presentViewController:nav animated:YES completion:nil];
    } @catch (NSException *e) { AZALog(@"🟩 estados en Chats: abrir %@ %@", e.name, e.reason); }
}
@end

static void AZAShow(void) { for (AZAStoryBar *b in gBars.allObjects) [b refresh]; }

#pragma mark - Lugar en la lista

static char kBar, kPinRow;
static NSHashTable *gPinRows;
static CGFloat gPlain = 0;            // alto normal de los filtros, si hay que fijarlo a mano
@interface WAChatListTableViewCellChipButtons : UITableViewCell
@end
@interface WAChatListViewController : UIViewController
@end

static UIViewController *AZAHost(UIView *v) {
    Class c = objc_getClass("WAChatListViewController");
    for (UIResponder *r = v; r; r = r.nextResponder) if ([r isKindOfClass:c]) return (UIViewController *)r;
    return nil;
}

// Restricción de arriba de los filtros + hueco del panel. WhatsApp sigue poniendo
// "su" margen (cambia solo); aquí se le suma el hueco.
static char kGap;
@interface AZATopGap : NSLayoutConstraint
@end
@implementation AZATopGap
- (void)setConstant:(CGFloat)c {
    [super setConstant:c + [objc_getAssociatedObject(self, &kGap) doubleValue]];
}
@end
static id AZAIvar(id o, const char *name, Class want) {
    Ivar v = class_getInstanceVariable(object_getClass(o), name);
    id x = v ? object_getIvar(o, v) : nil;
    return [x isKindOfClass:want] ? x : nil;
}
static BOOL AZAGap(UITableViewCell *cell, CGFloat gap) {
    NSLayoutConstraint *t = AZAIvar(cell, "topConstraint", NSLayoutConstraint.class);
    if (!t) return NO;
    if (![t isKindOfClass:AZATopGap.class]) {
        if (gap < 1) return YES;
        if (object_getClass(t) != NSLayoutConstraint.class) return NO;
        object_setClass(t, AZATopGap.class);
    }
    CGFloat now = [objc_getAssociatedObject(t, &kGap) doubleValue];
    if (fabs(now - gap) < 0.5) return YES;
    CGFloat base = t.constant - now;
    objc_setAssociatedObject(t, &kGap, @(gap), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    t.constant = base;
    return YES;
}

%hook WAChatListViewController
- (double)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    double h = %orig;
    // Automática: la mide la celda (abajo). Con altura fija, sumarla aquí.
    if ((h > 1 || gPlain > 1) && AZARowOn() && [ip isEqual:[(id)self indexPathForFiltersRow]]) return MAX(h, gPlain) + AZAExtra();
    return h;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (AZATrayOn()) AZALoad([(id)self userContext]);
}
%end

%hook WAChatListTableViewCellChipButtons
- (CGSize)systemLayoutSizeFittingSize:(CGSize)t withHorizontalFittingPriority:(UILayoutPriority)hp verticalFittingPriority:(UILayoutPriority)vp {
    CGFloat gap = AZAExtra();
    BOOL held = AZAGap(self, gap);
    CGSize s = %orig;
    if (!held && s.height >= 1) s.height += gap;        // plan B: sin restricción, se suma a mano
    if (gap > 0) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ AZALog(@"🟩 estados en Chats: la fila de filtros mide %.0f con el panel (sujeta=%d)", s.height, held); });
    }
    return s;
}
- (void)layoutSubviews {
    BOOL held = AZAGap(self, AZAExtra());
    %orig;
    AZAStoryBar *bar = objc_getAssociatedObject(self, &kBar);
    AZAPinsRow *pins = objc_getAssociatedObject(self, &kPinRow);
    CGFloat extra = AZAExtra();
    CGSize b = self.bounds.size;
    UIViewController *host = AZARowOn() && b.height > extra + 20 && b.width > 200 ? AZAHost(self) : nil;
    if (!host) {
        bar.hidden = pins.hidden = YES;
        if (!held) [(UIView *)AZAIvar(self, "chipGroup", UIView.class) setTransform:CGAffineTransformIdentity];
        static int asked = 0;
        if (!bar && !pins && AZARowOn() && b.height > 20 && self.window && asked < 3) {
            if (++asked > 1) gPlain = b.height;         // no bastó medirla sola: altura fija
            UIViewController *vc = AZAHost(self);
            AZALog(@"🟩 estados en Chats: fila sin espacio (%.0f), se vuelve a medir", b.height);
            dispatch_async(dispatch_get_main_queue(), ^{ if (OK(vc, reloadFiltersRowIfPresent)) [(id)vc reloadFiltersRowIfPresent]; });
        }
        return;
    }
    UIEdgeInsets in = self.safeAreaInsets;
    if (AZATrayOn()) {
        if (!bar) {
            AZABootMark();
            bar = [[AZAStoryBar alloc] initWithFrame:CGRectZero];
            objc_setAssociatedObject(self, &kBar, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gBars addObject:bar];
            [self addSubview:bar];
            AZALog(@"🟩 estados en Chats: panel puesto, fila %.0fx%.0f", b.width, b.height);
            bar.host = host;
            [bar refresh];
            id ctx = [(id)host userContext];
            dispatch_async(dispatch_get_main_queue(), ^{ AZALoad(ctx); });
        }
        bar.host = host;
        bar.hidden = NO;
        bar.frame = CGRectMake(12 + in.left, 4, b.width - 24 - in.left - in.right, AZAPanelH());
    } else bar.hidden = YES;
    if (AZAPinsOn()) {
        if (!pins) {
            AZABootMark();
            pins = [[AZAPinsRow alloc] initWithFrame:CGRectZero];
            objc_setAssociatedObject(self, &kPinRow, pins, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gPinRows addObject:pins];
            pins.host = host;
            [self addSubview:pins];
            AZALog(@"📌 fila de fijos puesta, fila %.0fx%.0f", b.width, b.height);
            dispatch_async(dispatch_get_main_queue(), ^{ [pins refresh]; });
        }
        pins.host = host;
        pins.hidden = NO;
        pins.frame = CGRectMake(in.left, 3 + (AZATrayOn() ? AZAPanelH() + 8 : 0), b.width - in.left - in.right, AZAPinsHeight());
    } else pins.hidden = YES;
    if (held) return;
    // Plan B: los filtros quedan centrados en toda la fila; bajarlos la mitad del hueco
    UIView *chips = AZAIvar(self, "chipGroup", UIView.class);
    CGAffineTransform down = CGAffineTransformMakeTranslation(0, extra / 2);
    if (chips && !CGAffineTransformEqualToTransform(chips.transform, down)) chips.transform = down;
}
%end

static void AZAReloadRow(void) {
    for (AZAPinsRow *p in gPinRows.allObjects) [p refresh];
    for (AZAPinsRow *b in [gBars.allObjects arrayByAddingObjectsFromArray:gPinRows.allObjects])
        if (OK(b.host, reloadFiltersRowIfPresent)) { [(id)b.host reloadFiltersRowIfPresent]; return; }
    // Todavía sin panel: buscar la lista de chats
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        NSMutableArray<UIViewController *> *q = [NSMutableArray array];
        if (w.rootViewController) [q addObject:w.rootViewController];
        while (q.count) {
            UIViewController *v = q.firstObject;
            [q removeObjectAtIndex:0];
            if (OK(v, reloadFiltersRowIfPresent)) { if (v.isViewLoaded) [(id)v reloadFiltersRowIfPresent]; return; }
            [q addObjectsFromArray:v.childViewControllers];
        }
    }
}

%ctor {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    // Hasta la b116 esta opción no hacía nada y a algunos se les prendió sola:
    // empieza apagada para que cada quien la elija.
    if (![d boolForKey:@"aza_tray_v2"]) {
        [d setBool:YES forKey:@"aza_tray_v2"];
        [d removeObjectForKey:@"status_tray"];
    }
    if ([d integerForKey:kBoot] >= 2) {
        [d removeObjectForKey:kBoot];
        [d setBool:NO forKey:@"status_tray"];
        [d setBool:NO forKey:@"more_pins"];
        AZALog(@"🟩 estados en Chats: WhatsApp se cerró dos veces al abrir; opción apagada (y la fila de fijos)");
    }
    Class vc = objc_getClass("WAChatListViewController"), cell = objc_getClass("WAChatListTableViewCellChipButtons");
    BOOL ok = cell && [vc instancesRespondToSelector:@selector(indexPathForFiltersRow)]
        && [vc instancesRespondToSelector:@selector(tableView:heightForRowAtIndexPath:)] && [vc instancesRespondToSelector:@selector(userContext)];
    AZALog(@"🧩 estados en Chats: %@", ok ? @"listo" : @"no compatible con esta versión");
    if (!ok) return;
    gBars = [NSHashTable weakObjectsHashTable];
    gPinRows = [NSHashTable weakObjectsHashTable];
    gPics = [NSCache new];
    gPics.countLimit = 80;
    %init;
    void (^look)(void) = ^{
        if (!AZATrayOn() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        for (AZAStoryBar *b in gBars.allObjects)
            if (b.window && !b.hidden && !b.host.presentedViewController) { AZALoad([(id)b.host userContext]); return; }
    };
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *x) { look(); }];
        t.tolerance = 8;
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), look);
    }];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"status_tray"] || [n.object isEqual:@"status_tray_top"] || [n.object isEqual:@"more_pins"]) dispatch_async(dispatch_get_main_queue(), ^{ AZAReloadRow(); });
        if ([n.object isEqual:@"square_avatars"]) dispatch_async(dispatch_get_main_queue(), ^{ AZAShow(); for (AZAPinsRow *p in gPinRows.allObjects) [p refresh]; });
    }];
}
