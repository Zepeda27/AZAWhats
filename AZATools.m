#import "AZATools.h"
#import "AZATheme.h"
#import "AZAPrefs.h"
#import "AZAVersion.h"
#import "AZALog.h"

#pragma mark - Centro de avisos

@interface AZANewsController ()
@property (nonatomic, copy) NSArray<NSDictionary *> *items;   // title, lines
@property (nonatomic, strong) UILabel *status;
@end

@implementation AZANewsController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [AZATheme t:@"Centro de avisos" en:@"News center"];
    [AZATheme styleTable:self.tableView];
    self.tableView.allowsSelection = NO;
    self.status = [UILabel new];
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.numberOfLines = 0;
    self.status.textColor = [UIColor secondaryLabelColor];
    self.status.text = [AZATheme t:@"Cargando…" en:@"Loading…"];
    self.tableView.backgroundView = self.status;
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
    [self load];
}

- (void)load {
    NSURL *u = [NSURL URLWithString:@"https://api.github.com/repos/Zepeda27/AZAWhats/releases?per_page=100"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:@"AZAWhats" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 15;
    __weak typeof(self) weak = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        id j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *items = [j isKindOfClass:NSArray.class] ? [AZANewsController parse:j] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weak) me = weak;
            if (!me) return;
            [me.refreshControl endRefreshing];
            if (items) me.items = items;
            me.status.text = me.items.count ? nil
                : [AZATheme t:@"No pude cargar los avisos.\nDesliza hacia abajo para reintentar."
                           en:@"Couldn't load the news.\nPull down to retry."];
            [me.tableView reloadData];
        });
    }] resume];
}

+ (NSArray *)parse:(NSArray *)releases {
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    NSDateFormatter *df = [NSDateFormatter new];
    df.locale = [NSLocale localeWithLocaleIdentifier:[AZATheme language]];
    [df setLocalizedDateFormatFromTemplate:@"d MMM"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in releases) {
        if (![r isKindOfClass:NSDictionary.class]) continue;
        NSString *tag = r[@"tag_name"], *body = r[@"body"], *when = r[@"published_at"];
        if (![tag isKindOfClass:NSString.class] || ![body isKindOfClass:NSString.class]) continue;
        // Solo versiones (b108) con novedades escritas en viñetas
        NSInteger build = [tag hasPrefix:@"b"] ? [tag substringFromIndex:1].integerValue : 0;
        if (build <= 0) continue;
        NSMutableArray *lines = [NSMutableArray array];
        for (NSString *raw in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *l = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (![l hasPrefix:@"•"]) continue;
            [lines addObject:[[l substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        }
        if (!lines.count) continue;
        NSDate *d = [when isKindOfClass:NSString.class] ? [iso dateFromString:when] : nil;
        NSString *title = [NSString stringWithFormat:@"v1.%ld%@%@", (long)build,
            d ? [@" · " stringByAppendingString:[df stringFromDate:d]] : @"",
            build == AZA_BUILD ? [AZATheme t:@" · instalada" en:@" · installed"] : @""];
        [out addObject:@{@"title": title, @"lines": lines, @"build": @(build)}];
    }
    // GitHub no siempre los entrega en orden
    [out sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"build" ascending:NO]]];
    return out;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.items.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self.items[s][@"lines"] count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return self.items[s][@"title"]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"n"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"n"];
    c.backgroundColor = [AZATheme card];
    c.textLabel.text = self.items[ip.section][@"lines"][ip.row];
    c.textLabel.numberOfLines = 0;
    c.textLabel.font = [UIFont systemFontOfSize:16];
    return c;
}
@end

#pragma mark - Respaldo de ajustes

@implementation AZASettingsBackup

// Además de los interruptores: color, letra, idioma y barra inferior. Nada de licencia ni de usuario.
+ (NSDictionary<NSString *, Class> *)extraKeys {
    return @{ @"aza_accent_hex": NSString.class, @"aza_font_family": NSString.class,
              @"aza_font_scale": NSNumber.class, @"azawhats_language": NSString.class,
              @"aza_tabs_on": NSArray.class, @"aza_tabs_seen": NSArray.class };
}

+ (NSURL *)writeFileWithToggles:(NSArray<NSString *> *)keys {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *on = [NSMutableDictionary dictionary], *extra = [NSMutableDictionary dictionary];
    for (NSString *k in keys) if (!AZAPending(k)) on[k] = @([d boolForKey:k]);
    [[self extraKeys] enumerateKeysAndObjectsUsingBlock:^(NSString *k, Class c, BOOL *stop) {
        id v = [d objectForKey:k];
        if ([v isKindOfClass:c]) extra[k] = v;
    }];
    NSDictionary *root = @{ @"app": @"AZAWhats", @"version": AZA_VERSION, @"opciones": on, @"apariencia": extra };
    NSData *data = [NSJSONSerialization dataWithJSONObject:root
        options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    NSDateFormatter *df = [NSDateFormatter new];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    df.dateFormat = @"yyyy-MM-dd";
    NSString *name = [NSString stringWithFormat:@"AZAWhats ajustes %@.json", [df stringFromDate:NSDate.date]];
    NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    return [data writeToURL:u atomically:YES] ? u : nil;
}

+ (NSInteger)applyFile:(NSURL *)url toggles:(NSArray<NSString *> *)keys {
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSDictionary *root = data.length && data.length < 200000
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![root isKindOfClass:NSDictionary.class] || ![root[@"app"] isEqual:@"AZAWhats"]) return -1;
    NSDictionary *on = root[@"opciones"], *extra = root[@"apariencia"];
    if (![on isKindOfClass:NSDictionary.class]) return -1;

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSInteger changed = 0;
    for (NSString *k in keys) {
        id v = on[k];
        if (AZAPending(k) || ![v isKindOfClass:NSNumber.class] || [d boolForKey:k] == [v boolValue]) continue;
        [d setBool:[v boolValue] forKey:k];
        [[NSNotificationCenter defaultCenter] postNotificationName:kAZAPrefChanged object:k];
        changed++;
    }
    if ([extra isKindOfClass:NSDictionary.class]) {
        NSDictionary *allowed = [self extraKeys];
        for (NSString *k in allowed) {
            id v = extra[k];
            if (![v isKindOfClass:allowed[k]] || [v isEqual:[d objectForKey:k]]) continue;
            [d setObject:v forKey:k];
            changed++;
        }
    }
    AZALog(@"📥 ajustes importados: %ld cambios", (long)changed);
    return changed;
}
@end
