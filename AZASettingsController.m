#import "AZASettingsController.h"
#import "AZATheme.h"
#import "AZAIcons.h"
#import "AZAFonts.h"
#import "AZAColors.h"
#import "AZALog.h"
#import "AZAVersion.h"

// Tipos de fila
typedef NS_ENUM(NSInteger, AZARowType) {
    AZARowToggle,   // interruptor (guarda BOOL en NSUserDefaults con 'key')
    AZARowButton,   // fila con flecha (acción por nombre de selector en 'key'; si no existe, "Próximamente")
};

@interface AZARow : NSObject
@property (nonatomic) AZARowType type;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) BOOL gold;
@end
@implementation AZARow @end

@interface AZASection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *icon;      // SF Symbol en la lista principal
@property (nonatomic, strong) NSArray<AZARow *> *rows;
@end
@implementation AZASection @end


// Menú de dos niveles con el mismo controlador:
//  - categoryIndex == NSNotFound  -> pantalla principal (lista de categorías)
//  - categoryIndex == n           -> solo las opciones de la categoría n
@interface AZASettingsController ()
@property (nonatomic, strong) NSArray<AZASection *> *sections;
@property (nonatomic) NSInteger categoryIndex;
@end

@implementation AZASettingsController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _categoryIndex = NSNotFound;
    }
    return self;
}

- (BOOL)isRoot { return self.categoryIndex == NSNotFound; }

// Opción que corresponde a una celda (solo dentro de una categoría)
- (AZARow *)rowAt:(NSInteger)i { return self.sections[self.categoryIndex].rows[i]; }

#pragma mark - Builders

static AZARow *T(NSString *title, NSString *sub, NSString *key, BOOL gold) {
    AZARow *r = [AZARow new];
    r.type = AZARowToggle; r.title = title; r.subtitle = sub; r.key = key; r.gold = gold;
    return r;
}
// Fila con flecha. 'key' es a la vez su icono y su acción: si existe un método con
// ese nombre se ejecuta; si no, muestra "Próximamente".
static AZARow *B(NSString *title, NSString *key) {
    AZARow *r = [AZARow new]; r.type = AZARowButton; r.title = title; r.key = key; return r;
}
static AZASection *S(NSString *header, NSString *icon, NSArray *rows) {
    AZASection *s = [AZASection new]; s.header = header; s.icon = icon; s.rows = rows; return s;
}

// Icono (SF Symbol) por fila
static NSString *AZAIconFor(NSString *key) {
    static NSDictionary *m; static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{
            // Privacidad
            @"hide_typing": @"ellipsis.bubble", @"hide_bluetick": @"checkmark.circle",
            @"hide_online": @"circle.dotted", @"hide_audio_mic": @"mic.slash",
            @"ghost_mode": @"theatermasks", @"scheduled_avail": @"clock",
            @"exceptions": @"person.2",
            // Estados
            @"status_stealth": @"eye.slash", @"status_download": @"arrow.down.circle",
            @"status_keep": @"clock.arrow.circlepath", @"status_ring": @"circle.circle",
            @"status_grid": @"square.grid.2x2",
            // Mensajes
            @"anti_revoke": @"trash.slash", @"view_once": @"1.circle",
            @"hide_forwarded": @"arrowshape.turn.up.right", @"confirm_call": @"phone",
            @"schedule_msg": @"calendar", @"auto_reply": @"bubble.left.and.bubble.right",
            @"translator": @"globe", @"time_capsule": @"hourglass",
            @"unlimited_forward": @"arrow.up.right", @"chat_stats": @"chart.bar",
            @"search_by_date": @"calendar.badge.clock", @"self_destruct": @"timer",
            // Multimedia
            @"original_quality": @"photo", @"audio_speed": @"gauge",
            @"record_calls": @"recordingtape", @"file_viewer": @"folder",
            @"transcribe_audio": @"text.bubble", @"pip_video": @"pip",
            @"chat_bubble": @"bubble.left.circle",
            // Seguridad
            @"faceid": @"faceid", @"blur_on_exit": @"eye.slash.circle",
            @"block_screenshots": @"rectangle.slash", @"antidetect": @"shield.lefthalf.filled",
            @"panic_gesture": @"exclamationmark.shield", @"intruder_photo": @"camera.viewfinder",
            @"emergency_wipe": @"trash.circle", @"hide_notif_content": @"bell.slash",
            // Apariencia
            @"fonts": @"textformat", @"text_size": @"textformat.size",
            @"themes": @"paintpalette", @"theme_per_chat": @"paintbrush",
            @"sounds": @"speaker.wave.2", @"app_icon": @"app.badge",
            @"nav_bar": @"squares.below.rectangle", @"toggleLanguage": @"character.bubble",
            @"block_ads": @"nosign", @"square_avatars": @"person.crop.square",
            // Ubicación
            @"fake_location": @"mappin.and.ellipse", @"fake_route": @"location.north.line",
            @"saved_locations": @"bookmark", @"location_history": @"clock.arrow.circlepath",
            // Contactos
            @"fake_contact": @"person.crop.circle.badge.questionmark", @"who_added": @"person.badge.minus",
            // Respaldo
            @"backup_export": @"arrow.up.doc", @"backup_import": @"arrow.down.doc",
            @"backup_auto": @"externaldrive.badge.timemachine",
            // Almacenamiento
            @"clearCacheTapped": @"trash", @"auto_clean": @"sparkles",
            // Avanzado
            @"background_mode": @"bolt.horizontal", @"open_links": @"link",
            @"auto_update": @"arrow.triangle.2.circlepath", @"aza_news": @"megaphone",
            @"update_auto": @"bell",
            @"write_unsaved": @"square.and.pencil", @"save_deleted_status": @"eye.trianglebadge.exclamationmark",
            // AZA
            @"openWeb": @"globe", @"openSupport": @"bubble.left", @"openCert": @"checkmark.seal",
            @"openGithub": @"chevron.left.forwardslash.chevron.right",
            @"aza_log": @"doc.text",
        };
    });
    return m[key];
}

- (void)buildModel {
    #define L(a,b) [AZATheme t:a en:b]

    self.sections = @[
        S(L(@"Privacidad", @"Privacy"), @"hand.raised", @[
            T(L(@"Ocultar \"escribiendo…\"", @"Hide \"typing…\""), nil, @"hide_typing", NO),
            T(L(@"Ocultar visto azul", @"Hide blue ticks"), nil, @"hide_bluetick", NO),
            T(L(@"Ocultar \"en línea\"", @"Hide \"online\""), nil, @"hide_online", NO),
            T(L(@"Audios sin micrófono azul", @"Listen audio silently"), nil, @"hide_audio_mic", NO),
            T(L(@"Modo Fantasma", @"Ghost Mode"), L(@"Toda la privacidad de golpe", @"All privacy at once"), @"ghost_mode", YES),
            T(L(@"Disponibilidad programada", @"Scheduled availability"), nil, @"scheduled_avail", NO),
            B(L(@"Excepciones por contacto", @"Per-contact exceptions"), @"exceptions"),
        ]),
        S(L(@"Estados", @"Status"), @"circle.dashed", @[
            T(L(@"Ver sin que se note", @"View without a trace"), nil, @"status_stealth", NO),
            T(L(@"Descargar estados", @"Download status"), nil, @"status_download", NO),
            T(L(@"Guardar estados vencidos", @"Keep expired status"), nil, @"status_keep", NO),
            T(L(@"Anillo de estado", @"Status ring"), nil, @"status_ring", NO),
            T(L(@"Novedades en cuadrícula", @"Status grid"), nil, @"status_grid", NO),
        ]),
        S(L(@"Mensajes", @"Messages"), @"message", @[
            T(L(@"Ver mensajes eliminados", @"See deleted messages"), nil, @"anti_revoke", NO),
            T(L(@"Guardar vistas una vez", @"Save view-once"), nil, @"view_once", NO),
            T(L(@"Ocultar \"Reenviado\"", @"Hide \"Forwarded\""), nil, @"hide_forwarded", NO),
            T(L(@"Confirmar antes de llamar", @"Confirm before calling"), nil, @"confirm_call", NO),
            T(L(@"Programar mensajes", @"Schedule messages"), nil, @"schedule_msg", NO),
            T(L(@"Respuestas automáticas", @"Auto replies"), nil, @"auto_reply", NO),
            T(L(@"Traductor en el chat (ES/EN)", @"In-chat translator (ES/EN)"), nil, @"translator", NO),
            T(L(@"Cápsula del tiempo", @"Time capsule"), nil, @"time_capsule", NO),
            T(L(@"Quitar límite de reenvío", @"Remove forward limit"), nil, @"unlimited_forward", NO),
            B(L(@"Estadísticas del chat", @"Chat statistics"), @"chat_stats"),
            T(L(@"Buscar por fecha", @"Search by date"), nil, @"search_by_date", NO),
            T(L(@"Autodestruir sin aviso", @"Self-destruct, no notice"), nil, @"self_destruct", NO),
        ]),
        S(L(@"Multimedia", @"Media"), @"photo.on.rectangle", @[
            T(L(@"Enviar en calidad original", @"Send in original quality"), nil, @"original_quality", NO),
            T(L(@"Velocidad de audios", @"Audio speed"), nil, @"audio_speed", NO),
            T(L(@"Grabar llamadas", @"Record calls"), nil, @"record_calls", NO),
            B(L(@"Visor de archivos", @"File viewer"), @"file_viewer"),
            T(L(@"Transcribir audios a texto", @"Transcribe audio"), nil, @"transcribe_audio", NO),
            T(L(@"Video flotante (PiP)", @"Floating video (PiP)"), nil, @"pip_video", NO),
            T(L(@"Burbuja de chat flotante", @"Floating chat bubble"), nil, @"chat_bubble", NO),
        ]),
        S(L(@"Seguridad", @"Security"), @"lock", @[
            T(L(@"Bloqueo con Face ID", @"Face ID lock"), nil, @"faceid", NO),
            T(L(@"Desenfocar al salir", @"Blur on exit"), nil, @"blur_on_exit", NO),
            T(L(@"Bloquear capturas", @"Block screenshots"), nil, @"block_screenshots", NO),
            T(L(@"Protección anti-detección", @"Anti-detection"), nil, @"antidetect", YES),
            T(L(@"Modo pánico por gesto", @"Panic gesture"), nil, @"panic_gesture", YES),
            T(L(@"Foto a quien falle el acceso", @"Photo on failed unlock"), nil, @"intruder_photo", NO),
            B(L(@"Borrado de emergencia", @"Emergency wipe"), @"emergency_wipe"),
            T(L(@"Ocultar contenido en notificaciones", @"Hide notification content"), nil, @"hide_notif_content", NO),
        ]),
        S(L(@"Apariencia", @"Appearance"), @"paintpalette", @[
            T(L(@"Avatares cuadrados", @"Square avatars"), nil, @"square_avatars", YES),
            B(L(@"Fuentes", @"Fonts"), @"fonts"),
            B(L(@"Tamaño de letra", @"Text size"), @"text_size"),
            B(L(@"Temas y colores", @"Themes & colors"), @"themes"),
            T(L(@"Tema por chat", @"Per-chat theme"), nil, @"theme_per_chat", NO),
            B(L(@"Sonidos", @"Sounds"), @"sounds"),
            B(L(@"Icono de la app", @"App icon"), @"app_icon"),
            B(L(@"Personalizar barra inferior", @"Customize bottom bar"), @"nav_bar"),
            B(L(@"Idioma: ", @"Language: "), @"toggleLanguage"),
            T(L(@"Bloquear anuncios de Meta", @"Block Meta ads"), nil, @"block_ads", NO),
        ]),
        S(L(@"Ubicación", @"Location"), @"location", @[
            T(L(@"Ubicación falsa fija", @"Fixed fake location"), nil, @"fake_location", NO),
            T(L(@"Ruta falsa en tiempo real", @"Live fake route"), nil, @"fake_route", NO),
            B(L(@"Ubicaciones guardadas", @"Saved locations"), @"saved_locations"),
            B(L(@"Historial de ubicaciones", @"Location history"), @"location_history"),
        ]),
        S(L(@"Contactos", @"Contacts"), @"person.crop.circle", @[
            B(L(@"Contacto falso", @"Fake contact"), @"fake_contact"),
            B(L(@"Quién te agendó o eliminó", @"Who added / removed you"), @"who_added"),
        ]),
        S(L(@"Respaldo", @"Backup"), @"arrow.clockwise.icloud", @[
            B(L(@"Exportar respaldo", @"Export backup"), @"backup_export"),
            B(L(@"Importar / restaurar", @"Import / restore"), @"backup_import"),
            T(L(@"Respaldo automático", @"Auto backup"), nil, @"backup_auto", NO),
        ]),
        S(L(@"Almacenamiento", @"Storage"), @"internaldrive", @[
            B(L(@"Borrar caché", @"Clear cache"), @"clearCacheTapped"),
            T(L(@"Limpieza automática", @"Auto clean"), nil, @"auto_clean", YES),
        ]),
        S(L(@"Avanzado", @"Advanced"), @"gearshape", @[
            T(L(@"Modo en segundo plano", @"Background mode"), nil, @"background_mode", NO),
            T(L(@"Abrir links en WhatsApp", @"Open links in WhatsApp"), nil, @"open_links", YES),
            T(L(@"Guardar estados borrados", @"Keep deleted status"), nil, @"save_deleted_status", NO),
            B(L(@"Escribir a número sin guardar", @"Message unsaved number"), @"write_unsaved"),
            B(L(@"Buscar actualización", @"Check for update"), @"auto_update"),
            T(L(@"Avisar de novedades al abrir", @"Notify updates on open"), nil, @"update_auto", YES),
            B(L(@"Centro de avisos AZA", @"AZA news center"), @"aza_news"),
        ]),
        S(@"AZA", @"info.circle", @[
            B(L(@"Página web", @"Website"), @"openWeb"),
            B(L(@"Soporte (@Zfull27)", @"Support (@Zfull27)"), @"openSupport"),
            B(L(@"Comprar certificado (@Zfull27)", @"Buy certificate (@Zfull27)"), @"openCert"),
            B(@"GitHub", @"openGithub"),
            B(L(@"Registro / Informe", @"Diagnostics log"), @"aza_log"),
        ]),
    ];
    #undef L
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildModel];
    [self refreshTitle];
    if ([self isRoot]) self.tableView.tableHeaderView = [self makeHeader];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 50;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
}

- (void)refreshTitle {
    self.title = [self isRoot] ? @"AZAWhats" : self.sections[self.categoryIndex].header;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    AZAFontsSetMenuOpen(YES);     // el menú se ve parejo, sin el tamaño custom
    [self buildModel];            // por si cambió el idioma dentro de una categoría
    [self refreshTitle];
    [self.tableView reloadData];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    AZAFontsSetMenuOpen(NO);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Aviso automático de novedades (silencioso: solo avisa si hay algo nuevo),
    // una vez por apertura y solo si el toggle está activo.
    static BOOL checkedThisOpen = NO;
    if ([self isRoot] && !checkedThisOpen && [[NSUserDefaults standardUserDefaults] boolForKey:@"update_auto"]) {
        checkedThisOpen = YES;
        [self azaCheckUpdate:YES];
    }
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
    name.text = @"AZAWhats · Grupo AZA · v1.0";
    name.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    name.textColor = [UIColor secondaryLabelColor];
    [h addSubview:aw]; [h addSubview:name];
    return h;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return [self isRoot] ? self.sections.count : self.sections[self.categoryIndex].rows.count;
}

- (void)setIcon:(NSString *)sym on:(UITableViewCell *)cell {
    if (!sym) return;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    cell.imageView.image = [UIImage systemImageNamed:sym withConfiguration:cfg];
    cell.imageView.tintColor = [AZATheme gold];
    cell.imageView.preferredSymbolConfiguration = cfg;
}

// Fila de la pantalla principal: icono, nombre y cuántas opciones hay activas
- (UITableViewCell *)categoryCell:(AZASection *)sec {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = sec.header;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
    NSInteger on = 0;
    for (AZARow *r in sec.rows)
        if (r.type == AZARowToggle && [[NSUserDefaults standardUserDefaults] boolForKey:r.key]) on++;
    cell.detailTextLabel.text = on ? [NSString stringWithFormat:@"%ld", (long)on] : nil;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    [self setIcon:sec.icon on:cell];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if ([self isRoot]) return [self categoryCell:self.sections[ip.row]];
    AZARow *row = [self rowAt:ip.row];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = row.title;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = row.subtitle;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    [self setIcon:AZAIconFor(row.key) on:cell];

    if (row.type == AZARowToggle) {
        UISwitch *sw = [UISwitch new];
        sw.on = [[NSUserDefaults standardUserDefaults] boolForKey:row.key];
        sw.onTintColor = row.gold ? [AZATheme gold] : [AZATheme accent];
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        if ([row.key isEqualToString:@"toggleLanguage"]) {
            cell.textLabel.text = [row.title stringByAppendingString:
                [[AZATheme language] isEqualToString:@"en"] ? @"English" : @"Español"];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if ([self isRoot]) {
        AZASettingsController *vc = [AZASettingsController new];
        vc.categoryIndex = ip.row;
        [self azaPush:vc];
        return;
    }
    AZARow *row = [self rowAt:ip.row];
    if (row.type != AZARowButton) return;
    SEL sel = NSSelectorFromString(row.key);
    if ([self respondsToSelector:sel]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self performSelector:sel];
        #pragma clang diagnostic pop
    } else {
        [self comingSoonTapped];   // aún no conectado
    }
}

- (void)toggleChanged:(UISwitch *)sw {
    AZARow *row = [self rowAt:sw.tag];
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:row.key];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - Actions

- (void)toggleLanguage {
    [AZATheme setLanguage:[[AZATheme language] isEqualToString:@"en"] ? @"es" : @"en"];
    [self buildModel];
    [self refreshTitle];
    [self.tableView reloadData];
}

- (void)clearCacheTapped {
    NSString *tmp = NSTemporaryDirectory();
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *f in [fm contentsOfDirectoryAtPath:tmp error:nil]) {
        [fm removeItemAtPath:[tmp stringByAppendingPathComponent:f] error:nil];
    }
    [self alert:[AZATheme t:@"Caché borrada" en:@"Cache cleared"] message:nil];
}

- (void)azaPush:(UIViewController *)vc {
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)app_icon { [self azaPush:[AZAIconPickerController new]]; }
- (void)fonts    { [self azaPush:[AZAFontPickerController new]]; }
- (void)text_size { [self azaPush:[AZATextSizeController new]]; }
- (void)themes   { [self azaPush:[AZAColorsController new]]; }

- (void)azaOpenURL:(NSString *)s {
    NSURL *u = [NSURL URLWithString:s];
    if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
}
- (void)openWeb     { [self azaOpenURL:@"https://t.me/Zfull27"]; }
- (void)openSupport { [self azaOpenURL:@"https://t.me/Zfull27"]; }
- (void)openCert    { [self azaOpenURL:@"https://t.me/Zfull27"]; }
- (void)openGithub  { [self azaOpenURL:@"https://github.com/Zepeda27/AZAWhats"]; }
- (void)aza_log     { [self azaPush:[AZALogController new]]; }

#pragma mark - Buscar actualización

- (void)auto_update { [self azaCheckUpdate:NO]; }   // manual: siempre avisa el resultado

// silent=YES => solo avisa si hay una versión nueva (no molesta si ya está al día).
- (void)azaCheckUpdate:(BOOL)silent {
    NSURL *u = [NSURL URLWithString:@"https://api.github.com/repos/Zepeda27/AZAWhats/releases/latest"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:@"AZAWhats" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 15;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            long code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? (long)[(NSHTTPURLResponse *)resp statusCode] : 0;
            if (err || !data || code >= 400) {
                if (!silent) [self alert:[AZATheme t:@"Sin conexión" en:@"No connection"]
                                 message:[AZATheme t:@"No pude revisar ahora. Probá de nuevo."
                                                   en:@"Couldn't check now. Try again."]];
                return;
            }
            NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![j isKindOfClass:[NSDictionary class]]) { if (!silent) [self alert:@"AZAWhats" message:@"—"]; return; }
            NSString *tag  = j[@"tag_name"] ?: @"";
            NSString *page = j[@"html_url"] ?: @"https://github.com/Zepeda27/AZAWhats/releases";
            NSString *body = j[@"body"];
            // ¿Hay un manifest.plist firmado? => instalación OTA de un toque.
            NSString *manifestURL = nil;
            for (NSDictionary *as in (j[@"assets"] ?: @[])) {
                if ([[as[@"name"] lowercaseString] isEqualToString:@"manifest.plist"]) {
                    manifestURL = as[@"browser_download_url"]; break;
                }
            }
            // tag tipo "b123" -> 123
            NSString *num = [[tag componentsSeparatedByCharactersInSet:
                             [[NSCharacterSet decimalDigitCharacterSet] invertedSet]]
                            componentsJoinedByString:@""];
            int latest = num.intValue;

            if (latest <= AZA_BUILD) {
                if (!silent) [self alert:[AZATheme t:@"Estás al día ✅" en:@"Up to date ✅"]
                                 message:[NSString stringWithFormat:[AZATheme t:@"Ya tenés la última versión (build %d)."
                                                                             en:@"You have the latest (build %d)."], AZA_BUILD]];
                return;
            }
            // Hay versión nueva
            BOOL ota = (manifestURL.length > 0);
            NSString *tail = ota
                ? [AZATheme t:@"Tocá Actualizar: se instala sola, sin firmar nada. 🎉"
                           en:@"Tap Update: it installs by itself, no signing. 🎉"]
                : [AZATheme t:@"Tocá Descargar, firmá con AZASing e instalá."
                           en:@"Tap Download, sign with AZASing and install."];
            NSString *msg = [NSString stringWithFormat:
                [AZATheme t:@"Tu versión: build %d\nNueva: build %d\n\n%@\n\n%@"
                         en:@"Your version: build %d\nNew: build %d\n\n%@\n\n%@"],
                AZA_BUILD, latest, (body.length ? body : @""), tail];
            UIAlertController *a = [UIAlertController
                alertControllerWithTitle:[AZATheme t:@"¡Hay una versión nueva! 🎉" en:@"New version available! 🎉"]
                                 message:msg
                          preferredStyle:UIAlertControllerStyleAlert];
            NSString *actTitle = ota ? [AZATheme t:@"Actualizar" en:@"Update"]
                                     : [AZATheme t:@"Descargar" en:@"Download"];
            [a addAction:[UIAlertAction actionWithTitle:actTitle
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *x) {
                if (ota) {
                    // Instalación OTA: iOS muestra "¿Instalar AZAWhats?" y la cambia sola.
                    NSCharacterSet *ok = [NSCharacterSet URLQueryAllowedCharacterSet];
                    NSString *enc = [manifestURL stringByAddingPercentEncodingWithAllowedCharacters:ok];
                    [self azaOpenURL:[NSString stringWithFormat:
                        @"itms-services://?action=download-manifest&url=%@", enc]];
                } else {
                    [self azaOpenURL:page];
                }
            }]];
            [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Ahora no" en:@"Not now"]
                                                  style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        });
    }];
    [task resume];
}

- (void)write_unsaved {
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:[AZATheme t:@"Escribir sin guardar" en:@"Message unsaved"]
                         message:[AZATheme t:@"Escribí el número con código de país (ej: 504XXXXXXXX)."
                                           en:@"Enter number with country code (e.g. 504XXXXXXXX)."]
                  preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"504XXXXXXXX";
        tf.keyboardType = UIKeyboardTypePhonePad;
    }];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Abrir chat" en:@"Open chat"]
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) {
        NSString *raw = a.textFields.firstObject.text ?: @"";
        NSString *digits = [[raw componentsSeparatedByCharactersInSet:
                             [[NSCharacterSet decimalDigitCharacterSet] invertedSet]]
                            componentsJoinedByString:@""];
        if (digits.length < 6) return;
        [self azaOpenURL:[NSString stringWithFormat:@"https://wa.me/%@", digits]];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"]
                                          style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)comingSoonTapped {
    [self alert:[AZATheme t:@"Próximamente" en:@"Coming soon"]
        message:[AZATheme t:@"Esta función se conecta en la siguiente actualización."
                         en:@"This feature will be connected in the next update."]];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
