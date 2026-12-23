#import "AZAChats.h"
#import "AZACards.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <CoreData/CoreData.h>
#import <objc/runtime.h>

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
#define OK(o, s) [(id)(o) respondsToSelector:@selector(s)]

@interface NSObject (AZAChats)
- (id)userContext;
- (id)chatStorage;
- (id)preferences;
- (NSManagedObjectContext *)managedObjectContext;
- (NSPredicate *)predicateForLockedChats;
- (id)chatJID;
- (id)chatSession;
+ (id)newWithManagedChatSession:(id)managed;
- (NSString *)stringRepresentation;
- (NSString *)displayName;
- (id)userJIDIfUserOrIncomingStatusJID;
- (id)profilePictureJID;
- (id)profilePictureManager;
- (id)loadCachedProfilePictureThumbnailForIdentifierProviding:(id)jid;
@end

static UIImage *AZAFace(id jid);
@interface AZAChat ()
@property (nonatomic, strong) id who;
@end
@implementation AZAChat { BOOL _asked; UIImage *_face; }
- (UIImage *)face {                                            // hasta que se va a ver: son cientos
    if (!_asked) { _asked = YES; @try { _face = AZAFace(self.who); } @catch (__unused NSException *e) {} }
    return _face;
}
@end

id AZAWAContext(void) {
    static __weak id kept;
    id k = kept;
    if (k) return k;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            NSMutableArray<UIViewController *> *todo = [NSMutableArray array];
            if (w.rootViewController) [todo addObject:w.rootViewController];
            for (NSUInteger i = 0; i < todo.count && i < 60; i++) {
                id c = OK(todo[i], userContext) ? [(id)todo[i] userContext] : nil;
                if (OK(c, chatStorage) && OK(c, profilePictureManager)) { kept = c; return c; }
                [todo addObjectsFromArray:todo[i].childViewControllers];
            }
        }
    }
    return nil;
}

NSString *AZAJidText(id x) {
    if ([x isKindOfClass:NSString.class]) return x;
    for (int i = 0; x && i < 3; i++) {
        if (OK(x, stringRepresentation)) { NSString *s = [x stringRepresentation]; return [s isKindOfClass:NSString.class] ? s : nil; }
        x = OK(x, chatJID) ? [x chatJID] : OK(x, chatSession) ? [x chatSession] : nil;
    }
    return nil;
}

static UIImage *AZAFace(id jid) {
    id ctx = AZAWAContext();
    if (OK(jid, userJIDIfUserOrIncomingStatusJID)) jid = [jid userJIDIfUserOrIncomingStatusJID] ?: jid;
    id pm = OK(ctx, profilePictureManager) ? [ctx profilePictureManager] : nil, pj = OK(jid, profilePictureJID) ? [jid profilePictureJID] : nil;
    if (!pj || !OK(pm, loadCachedProfilePictureThumbnailForIdentifierProviding:)) return nil;
    id item = [pm loadCachedProfilePictureThumbnailForIdentifierProviding:pj];
    UIImage *i = OK(item, image) ? [(UIImageView *)item image] : nil;
    return [i isKindOfClass:UIImage.class] ? i : nil;
}

NSArray<AZAChat *> *AZAChatList(void) {
    id ctx = AZAWAContext(), cs = OK(ctx, chatStorage) ? [ctx chatStorage] : nil;
    NSManagedObjectContext *moc = OK(cs, managedObjectContext) ? [cs managedObjectContext] : nil;
    // Sin forma de saber cuáles están bloqueados, mejor no enseñar ninguno
    if (![moc isKindOfClass:NSManagedObjectContext.class] || !OK(cs, predicateForLockedChats)) { AZALog(@"💬 lista de chats: sin acceso"); return @[]; }
    NSMutableArray *out = [NSMutableArray array];
    @try {
        NSDictionary *has = [NSEntityDescription entityForName:@"WAChatSession" inManagedObjectContext:moc].attributesByName;
        for (NSString *k in @[@"contactJID", @"sessionType", @"lastMessageDate"]) if (!has[k]) { AZALog(@"💬 lista de chats: falta %@", k); return @[]; }
        NSError *e = nil;
        NSFetchRequest *lock = [NSFetchRequest fetchRequestWithEntityName:@"WAChatSession"];
        lock.predicate = [cs predicateForLockedChats];
        lock.resultType = NSManagedObjectIDResultType;
        NSArray *locked = [moc executeFetchRequest:lock error:&e];
        if (!lock.predicate || !locked) { AZALog(@"💬 lista de chats: %@", e.localizedDescription); return @[]; }
        NSSet *skip = [NSSet setWithArray:locked];
        NSMutableArray *rules = [NSMutableArray arrayWithObject:[NSPredicate predicateWithFormat:@"sessionType IN %@ AND lastMessageDate != nil", @[@0, @1]]];
        for (NSString *k in @[@"removed", @"hidden"]) if (has[k]) [rules addObject:[NSPredicate predicateWithFormat:@"%K != YES", k]];
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"WAChatSession"];
        r.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:rules];
        r.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"lastMessageDate" ascending:NO]];
        r.fetchLimit = 500;
        NSArray *a = [moc executeFetchRequest:r error:&e];
        Class wrap = objc_getClass("WAMutableChatSession");          // el chat como lo usa WhatsApp: con nombre, JID y tema
        if (![wrap respondsToSelector:@selector(newWithManagedChatSession:)]) wrap = nil;
        for (NSManagedObject *o in a) {
            if ([skip containsObject:o.objectID]) continue;
            id w = wrap ? [wrap newWithManagedChatSession:o] : nil;
            AZAChat *c = [AZAChat new];
            c.other = [o valueForKey:@"contactJID"];
            c.jid = AZAJidText(w) ?: c.other;
            if (!c.jid.length) continue;
            NSString *n = OK(w, displayName) ? [w displayName] : nil;
            if (![n isKindOfClass:NSString.class] || !n.length) n = has[@"partnerName"] ? [o valueForKey:@"partnerName"] : nil;
            c.name = [n isKindOfClass:NSString.class] && n.length ? n : [c.other componentsSeparatedByString:@"@"].firstObject;
            c.group = [[o valueForKey:@"sessionType"] intValue] == 1;
            NSString *id_ = o.objectID.URIRepresentation.lastPathComponent;        // "p123"
            c.pk = [id_ hasPrefix:@"p"] ? [id_ substringFromIndex:1].longLongValue : 0;
            c.who = OK(w, chatJID) ? [w chatJID] : nil;
            c.session = w;
            [out addObject:c];
        }
        AZALog(@"💬 lista de chats: %lu (%lu bloqueados no se enseñan)", (unsigned long)out.count, (unsigned long)locked.count);
    } @catch (NSException *e) { AZALog(@"💬 lista de chats: %@", e.name); return @[]; }
    return out;
}

UIView *AZAFaceView(UIImage *face, BOOL group, CGFloat side) {
    UIImageView *v = [[UIImageView alloc] initWithImage:face ?: [UIImage systemImageNamed:group ? @"person.2.fill" : @"person.fill"]];
    v.contentMode = face ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    v.backgroundColor = [AZATheme separator]; v.tintColor = UIColor.secondaryLabelColor;
    v.layer.cornerRadius = [NSUserDefaults.standardUserDefaults boolForKey:@"square_avatars"] ? side * 0.26 : side / 2;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[[v.widthAnchor constraintEqualToConstant:side], [v.heightAnchor constraintEqualToConstant:side]]];
    return v;
}

#pragma mark - Elegir

@interface AZAChatPicker () <UISearchResultsUpdating>
@property (nonatomic, copy) void (^pick)(AZAChat *);
@property (nonatomic, copy) NSArray<AZAChat *> *all, *shown;
@end
@implementation AZAChatPicker
+ (void)from:(UIViewController *)vc title:(NSString *)title groups:(BOOL)groups pick:(void (^)(AZAChat *))pick {
    AZAChatPicker *p = [[self alloc] initWithStyle:UITableViewStyleInsetGrouped];
    p.title = title; p.pick = pick;
    NSArray *a = AZAChatList();
    p.all = p.shown = groups ? a : [a filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"group == NO"]];
    [vc presentViewController:[[UINavigationController alloc] initWithRootViewController:p] animated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 60;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    UISearchController *s = [[UISearchController alloc] initWithSearchResultsController:nil];
    s.searchResultsUpdater = self; s.obscuresBackgroundDuringPresentation = NO;
    s.searchBar.placeholder = T(@"Buscar", @"Search");
    self.navigationItem.searchController = s;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)s {
    NSString *q = [s.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    self.shown = q.length ? [self.all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", q]] : self.all;
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, self.shown.count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!self.shown.count) return AZACardTitle(self.all.count ? T(@"Sin resultados", @"No results") : T(@"No se pudieron leer los chats", @"Couldn't read the chats"), nil);
    AZAChat *c = self.shown[ip.row];
    UITableViewCell *cell = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[AZAFaceView(c.face, c.group, 40), AZAText(c.name, 16, UIFontWeightSemibold, UIColor.labelColor)]), 8);
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)self.shown.count) return;
    AZAChat *c = self.shown[ip.row];
    void (^pick)(AZAChat *) = self.pick;
    self.navigationItem.searchController.active = NO;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ pick(c); }];
}
@end
