#import "AZASettingsController.h"
#import "AZATheme.h"
#import "AZALicense.h"

// Tipos de fila
typedef NS_ENUM(NSInteger, AZARowType) {
    AZARowToggle,   // interruptor (guarda BOOL en NSUserDefaults con 'key')
    AZARowButton,   // botón de acción (selector por nombre en 'key')
    AZARowInfo,     // texto informativo (title + value)
};

@interface AZARow : NSObject
@property (nonatomic) AZARowType type;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *value;
@property (nonatomic) BOOL gold;   // acento dorado en el switch
@end
@implementation AZARow @end

@interface AZASection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSArray<AZARow *> *rows;
@property (nonatomic) BOOL licenseGate; // sección de licencia (siempre activa)
@end
@implementation AZASection @end


@interface AZASettingsController ()
@property (nonatomic, strong) NSArray<AZASection *> *sections;
@end

@implementation AZASettingsController

// Estilo agrupado nativo (como los ajustes de WhatsApp/iOS)
- (instancetype)init {
    if (@available(iOS 13.0, *)) {
        return [super initWithStyle:UITableViewStyleInsetGrouped];
    }
    return [super initWithStyle:UITableViewStyleGrouped];
}

#pragma mark - Builders

static AZARow *T(NSString *title, NSString *sub, NSString *key, BOOL gold) {
    AZARow *r = [AZARow new];
    r.type = AZARowToggle; r.title = title; r.subtitle = sub; r.key = key; r.gold = gold;
    return r;
}
static AZARow *B(NSString *title, NSString *selectorName) {
    AZARow *r = [AZARow new]; r.type = AZARowButton; r.title = title; r.key = selectorName; return r;
}
static AZASection *S(NSString *header, NSArray *rows) {
    AZASection *s = [AZASection new]; s.header = header; s.rows = rows; return s;
}

// Icono (SF Symbol) por fila, estilo nativo de WhatsApp
static NSString *AZAIconFor(NSString *key) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{
            @"hide_typing": @"ellipsis.bubble",
            @"hide_bluetick": @"checkmark.circle",
            @"hide_online": @"circle.dotted",
            @"ghost_mode": @"theatermasks",
            @"status_stealth": @"eye.slash",
            @"status_download": @"arrow.down.circle",
            @"status_keep": @"clock.arrow.circlepath",
            @"anti_revoke": @"trash.slash",
            @"view_once": @"1.circle",
            @"translator": @"globe",
            @"faceid": @"faceid",
            @"panic": @"exclamationmark.shield",
            @"antidetect": @"shield.lefthalf.filled",
            @"block_ads": @"nosign",
            @"toggleLanguage": @"character.bubble",
            @"clearCacheTapped": @"trash",
            @"autoclean": @"sparkles",
        };
    });
    return m[key];
}

- (void)buildModel {
    #define L(a,b) [AZATheme t:a en:b]

    NSArray *feature = @[
        S(L(@"Privacidad", @"Privacy"), @[
            T(L(@"Ocultar \"escribiendo…\"", @"Hide \"typing…\""), nil, @"hide_typing", NO),
            T(L(@"Ocultar visto azul", @"Hide blue ticks"), nil, @"hide_bluetick", NO),
            T(L(@"Ocultar \"en línea\"", @"Hide \"online\""), nil, @"hide_online", NO),
            T(L(@"Modo Fantasma", @"Ghost Mode"), L(@"Toda la privacidad de golpe", @"All privacy at once"), @"ghost_mode", YES),
        ]),
        S(L(@"Estados", @"Status"), @[
            T(L(@"Ver sin que se note", @"View without a trace"), nil, @"status_stealth", NO),
            T(L(@"Descargar estados", @"Download status"), nil, @"status_download", NO),
            T(L(@"Guardar estados vencidos", @"Keep expired status"), nil, @"status_keep", NO),
        ]),
        S(L(@"Mensajes", @"Messages"), @[
            T(L(@"Ver mensajes eliminados", @"See deleted messages"), nil, @"anti_revoke", NO),
            T(L(@"\"Ver una vez\" sin límite", @"Unlimited view-once"), nil, @"view_once", NO),
            T(L(@"Traductor en el chat (ES/EN)", @"In-chat translator (ES/EN)"), nil, @"translator", NO),
        ]),
        S(L(@"Seguridad", @"Security"), @[
            T(L(@"Bloqueo con Face ID", @"Face ID lock"), nil, @"faceid", NO),
            T(L(@"Modo pánico por gesto", @"Panic gesture"), nil, @"panic", YES),
            T(L(@"Protección anti-detección", @"Anti-detection"), nil, @"antidetect", YES),
        ]),
        S(L(@"Apariencia", @"Appearance"), @[
            T(L(@"Bloquear anuncios de Meta", @"Block Meta ads"), nil, @"block_ads", NO),
            B(L(@"Idioma: ", @"Language: "), @"toggleLanguage"),
        ]),
        S(L(@"Almacenamiento", @"Storage"), @[
            B(L(@"Borrar caché", @"Clear cache"), @"clearCacheTapped"),
            T(L(@"Limpieza automática", @"Auto clean"), nil, @"autoclean", YES),
        ]),
    ];

    self.sections = feature;
    #undef L
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AZAWhats";
    [self buildModel];
    self.tableView.tableHeaderView = [self makeHeader];
}

- (UIView *)makeHeader {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 120)];

    UILabel *aw = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, h.bounds.size.width, 52)];
    aw.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    aw.textAlignment = NSTextAlignmentCenter;
    aw.text = @"AW";
    aw.font = [UIFont systemFontOfSize:44 weight:UIFontWeightHeavy];
    aw.textColor = [AZATheme gold];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(0, 80, h.bounds.size.width, 22)];
    name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    name.textAlignment = NSTextAlignmentCenter;
    name.text = [NSString stringWithFormat:@"AZAWhats · Grupo AZA · v1.0"];
    name.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    name.textColor = [UIColor secondaryLabelColor];

    [h addSubview:aw];
    [h addSubview:name];
    return h;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.sections[s].rows.count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return self.sections[s].header; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return self.sections[s].footer; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    AZASection *sec = self.sections[ip.section];
    AZARow *row = sec.rows[ip.row];
    BOOL locked = NO; (void)sec;

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = row.title;
    cell.detailTextLabel.text = row.subtitle;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    NSString *sym = AZAIconFor(row.key);
    if (sym) {
        cell.imageView.image = [UIImage systemImageNamed:sym];
        cell.imageView.tintColor = [UIColor labelColor];
    }

    if (locked) {
        cell.textLabel.textColor = [UIColor tertiaryLabelColor];
        UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
        lock.tintColor = [UIColor tertiaryLabelColor];
        cell.accessoryView = lock;
        return cell;
    }

    switch (row.type) {
        case AZARowToggle: {
            UISwitch *sw = [UISwitch new];
            sw.on = [[NSUserDefaults standardUserDefaults] boolForKey:row.key];
            sw.onTintColor = row.gold ? [AZATheme gold] : [AZATheme accent];
            sw.tag = ip.section * 1000 + ip.row;
            [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            break;
        }
        case AZARowButton: {
            cell.textLabel.textColor = [AZATheme accent];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            if ([row.key isEqualToString:@"toggleLanguage"]) {
                cell.textLabel.text = [row.title stringByAppendingString:
                    [[AZATheme language] isEqualToString:@"en"] ? @"English" : @"Español"];
            }
            break;
        }
        case AZARowInfo: {
            cell.detailTextLabel.text = nil;
            UILabel *val = [[UILabel alloc] init];
            val.text = row.value;
            val.font = [UIFont systemFontOfSize:15];
            BOOL activeState = [row.value isEqualToString:[AZATheme t:@"Activo" en:@"Active"]];
            val.textColor = activeState ? [UIColor systemGreenColor]
                                        : [UIColor systemRedColor];
            [val sizeToFit];
            cell.accessoryView = val;
            break;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    AZASection *sec = self.sections[ip.section];
    AZARow *row = sec.rows[ip.row];
    if (row.type != AZARowButton) return;

    SEL sel = NSSelectorFromString(row.key);
    if ([self respondsToSelector:sel]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self performSelector:sel];
        #pragma clang diagnostic pop
    }
    [t deselectRowAtIndexPath:ip animated:YES];
}

- (void)toggleChanged:(UISwitch *)sw {
    NSInteger s = sw.tag / 1000, r = sw.tag % 1000;
    AZARow *row = self.sections[s].rows[r];
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:row.key];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - Actions

- (void)requestActivationTapped {
    [self alert:[AZATheme t:@"Enviando solicitud…" en:@"Sending request…"] message:nil];
    [AZALicense.shared requestActivation:^(BOOL ok, NSString *message) {
        [self dismissViewControllerAnimated:YES completion:^{
            [self alert:ok ? [AZATheme t:@"Solicitud enviada" en:@"Request sent"]
                           : [AZATheme t:@"No se pudo enviar" en:@"Could not send"]
                message:ok ? [AZATheme t:@"AZA recibirá tu solicitud en Telegram. Cuando apruebe, se desbloquea solo."
                                     en:@"AZA will get your request on Telegram. It unlocks automatically once approved."]
                           : nil];
        }];
    }];
}

- (void)toggleLanguage {
    [AZATheme setLanguage:[[AZATheme language] isEqualToString:@"en"] ? @"es" : @"en"];
    [self buildModel];
    [self.tableView reloadData];
}

- (void)clearCacheTapped {
    // Limpieza básica del caché temporal de la app (seguro, no toca chats).
    NSString *tmp = NSTemporaryDirectory();
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *f in [fm contentsOfDirectoryAtPath:tmp error:nil]) {
        [fm removeItemAtPath:[tmp stringByAppendingPathComponent:f] error:nil];
    }
    [self alert:[AZATheme t:@"Caché borrada" en:@"Cache cleared"] message:nil];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
