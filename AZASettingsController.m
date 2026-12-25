#import "AZASettingsController.h"
#import "AZATheme.h"
#import "AZACards.h"
#import "AZAIcons.h"
#import "AZAFonts.h"
#import "AZAColors.h"
#import "AZALog.h"
#import "AZAVersion.h"
#import "AZAPrefs.h"
#import "AZATools.h"
#import "AZANotes.h"
#import "AZAVault.h"
#import "AZACallRec.h"
#import "AZAStorage.h"
#import "AZAProfile.h"
#import "AZABackup.h"
#import "AZATabs.h"
#import "AZAPrivacy.h"
#import "AZAStats.h"
#import "AZAChats.h"
#import "AZAFiles.h"
#import "AZASounds.h"
#import "AZAIntruder.h"
#import "AZACapsule.h"
#import "AZAWaiting.h"
#import "AZAAlerts.h"
#import "AZAPlaces.h"
#import "AZAGuest.h"
#import "AZAWords.h"
#import "AZAPins.h"
#import "AZAWall.h"
#import "AZABubbles.h"
#import "AZANotifSound.h"
#import "AZAReminders.h"
#import "AZAFakeContacts.h"
#import "AZAKeepAwake.h"
#import "AZAFocus.h"
#import "AZAAwake.h"
#import <objc/message.h>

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


// Celda con las medidas de los Ajustes de WhatsApp: icono centrado en una
// columna fija (34 pt), texto a 64 pt, fila de 52 pt y flecha gris.
@interface AZACell : UITableViewCell
@property (nonatomic, strong) UIImageView *icon;
@property (nonatomic, strong) UILabel *title;
@property (nonatomic, strong) UILabel *sub;
@property (nonatomic, strong) UILabel *value;
@end
@implementation AZACell
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) {
        self.backgroundColor = [AZATheme card];

        _icon = [UIImageView new];
        _icon.contentMode = UIViewContentModeCenter;
        _icon.tintColor = [UIColor labelColor];

        _title = [UILabel new];
        _title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
        _title.textColor = [UIColor labelColor];
        _title.numberOfLines = 2;

        _sub = [UILabel new];
        _sub.font = [UIFont systemFontOfSize:13];
        _sub.textColor = [UIColor secondaryLabelColor];
        _sub.numberOfLines = 2;
        _sub.hidden = YES;

        _value = [UILabel new];
        _value.font = [UIFont systemFontOfSize:17];
        _value.textColor = [UIColor secondaryLabelColor];
        [_value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_value setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _sub]];
        text.axis = UILayoutConstraintAxisVertical;
        text.spacing = 1;

        UIView *c = self.contentView;
        for (UIView *v in @[_icon, text, _value]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [c addSubview:v];
        }
        NSLayoutConstraint *minH = [c.heightAnchor constraintGreaterThanOrEqualToConstant:52];
        minH.priority = 999;   // no pelear con la altura temporal de la tabla
        [NSLayoutConstraint activateConstraints:@[
            minH,
            [_icon.centerXAnchor constraintEqualToAnchor:c.leadingAnchor constant:34],
            [_icon.centerYAnchor constraintEqualToAnchor:c.centerYAnchor],
            [text.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:64],
            [text.centerYAnchor constraintEqualToAnchor:c.centerYAnchor],
            [text.topAnchor constraintGreaterThanOrEqualToAnchor:c.topAnchor constant:7],
            [text.bottomAnchor constraintLessThanOrEqualToAnchor:c.bottomAnchor constant:-7],
            [_value.leadingAnchor constraintEqualToAnchor:text.trailingAnchor constant:8],
            [_value.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-8],
            [_value.centerYAnchor constraintEqualToAnchor:c.centerYAnchor],
        ]];
    }
    return self;
}
- (void)setSymbol:(NSString *)name {
    if (!name) return;
    self.icon.image = [UIImage systemImageNamed:name withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium]];
}
- (void)showArrow {
    UIImageView *a = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.right" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]]];
    a.tintColor = [AZATheme chevron];
    self.accessoryView = a;
}
@end


// Menú de dos niveles con el mismo controlador:
//  - categoryIndex == NSNotFound  -> pantalla principal (lista de categorías)
//  - categoryIndex == n           -> solo las opciones de la categoría n
@interface AZASettingsController ()
@property (nonatomic, strong) NSArray<AZASection *> *sections;
@property (nonatomic) NSInteger categoryIndex;
@end

@implementation AZASettingsController
{
    UIView *_restartBar;
}

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _categoryIndex = NSNotFound;
    }
    return self;
}

- (BOOL)isRoot { return self.categoryIndex == NSNotFound; }

// Tarjetas de la pantalla principal: cada una agrupa categorías (por su índice)
// Distribución en tarjetas de la pantalla principal (índices de self.sections).
// IMPORTANTE: al agregar o reordenar secciones hay que actualizar estos índices.
// Aun así, -rootCards de abajo corrige índices fuera de rango y agrega al final
// cualquier sección que falte, para que nunca se oculte ninguna por descuido.
+ (NSArray<NSArray<NSNumber *> *> *)cards {
    return @[
        @[@0, @4],                // Privacidad, Seguridad
        @[@1, @2, @3, @9, @8],    // Estados, Mensajes, Multimedia, Contactos, Ubicación
        @[@5, @6, @7],            // Notificaciones, Recordatorios, Apariencia
        @[@10, @11, @12],         // Respaldo, Almacenamiento, Avanzado
        @[@13],                   // AZA
    ];
}
// Versión saneada: quita índices inválidos/repetidos y agrega las secciones que
// falten (ninguna sección puede quedar inalcanzable).
- (NSArray<NSArray<NSNumber *> *> *)rootCards {
    NSInteger n = self.sections.count;
    NSMutableArray<NSArray<NSNumber *> *> *out = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    for (NSArray<NSNumber *> *card in [AZASettingsController cards]) {
        NSMutableArray<NSNumber *> *keep = [NSMutableArray array];
        for (NSNumber *idx in card) {
            NSInteger i = idx.integerValue;
            if (i >= 0 && i < n && ![seen containsObject:@(i)]) { [keep addObject:@(i)]; [seen addObject:@(i)]; }
        }
        if (keep.count) [out addObject:keep];
    }
    NSMutableArray<NSNumber *> *missing = [NSMutableArray array];
    for (NSInteger i = 0; i < n; i++) if (![seen containsObject:@(i)]) [missing addObject:@(i)];
    if (missing.count) [out addObject:missing];
    return out;
}
- (NSInteger)categoryAt:(NSIndexPath *)ip {
    return [self rootCards][ip.section][ip.row].integerValue;
}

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
static AZARow *BS(NSString *title, NSString *sub, NSString *key) { AZARow *r = B(title, key); r.subtitle = sub; return r; }
static NSInteger AZAUndoSecs(void) {
    NSInteger n = [NSUserDefaults.standardUserDefaults integerForKey:@"aza_undo_secs"];
    return n ?: 5;
}
static AZASection *S(NSString *header, NSString *icon, NSArray *rows) {
    AZASection *s = [AZASection new]; s.header = header; s.icon = icon;
    // Primero lo que ya funciona; lo pendiente, al final
    NSMutableArray *ready = [NSMutableArray array], *pending = [NSMutableArray array];
    for (AZARow *r in rows) [(AZAPending(r.key) ? pending : ready) addObject:r];
    s.rows = [ready arrayByAddingObjectsFromArray:pending];
    return s;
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
            @"status_keep": @"clock.arrow.circlepath", @"status_ring": @"circle.circle", @"channels_stack": @"square.stack.3d.up", @"status_saved": @"photo.on.rectangle.angled",
            @"status_grid": @"square.grid.3x3", @"status_tray": @"rectangle.topthird.inset.filled", @"status_tray_top": @"arrow.up.square",
            // Mensajes
            @"anti_revoke": @"trash.slash", @"view_once": @"1.circle",
            @"hide_forwarded": @"arrowshape.turn.up.right", @"forward_no_label": @"paperplane", @"confirm_call": @"phone",
            @"confirm_voice": @"mic.circle", @"confirm_sticker": @"face.smiling",
            @"chat_notes": @"note.text", @"notes_list": @"list.bullet.rectangle",
            @"quick_replies": @"bolt", @"quick_list": @"text.badge.plus",
            @"auto_reply": @"bubble.left.and.bubble.right",
            @"translator": @"globe", @"auto_translate": @"character.bubble", @"undo_send": @"arrow.uturn.backward.circle", @"undo_secs": @"timer", @"more_pins": @"pin", @"pins_list": @"list.star", @"keywords": @"bell.and.waveform", @"keyword_list": @"text.magnifyingglass", @"time_capsule": @"hourglass",
            @"unlimited_forward": @"arrow.up.right", @"chat_stats": @"chart.bar",
            @"waiting": @"bubble.left.and.exclamationmark.bubble.right", @"self_destruct": @"timer",
            // Multimedia
            @"always_hd": @"photo", @"send_original": @"doc.badge.arrow.up",
            @"call_rec": @"recordingtape", @"calls_list": @"phone.circle", @"file_viewer": @"folder",
            @"chat_bubble": @"bubble.left.circle",
            // Seguridad
            @"faceid": @"faceid", @"blur_on_exit": @"eye.slash.circle",
            @"block_screenshots": @"rectangle.slash", @"antidetect": @"shield.lefthalf.filled",
            @"panic_gesture": @"exclamationmark.shield", @"intruder_photo": @"camera.viewfinder", @"intruder_list": @"person.crop.rectangle", @"bad_links": @"exclamationmark.shield", @"quiet_read": @"book", @"guest_mode": @"person.badge.key", @"guest_now": @"hand.point.up.left",
            @"emergency_wipe": @"trash.circle", @"hide_notif_content": @"bell.slash",
            // Apariencia
            @"fonts": @"textformat", @"text_size": @"textformat.size",
            @"themes": @"paintpalette", @"theme_per_chat": @"paintbrush", @"theme_all": @"rectangle.3.group", @"theme_veil": @"circle.lefthalf.filled", @"send_fx": @"sparkles", @"bubble_custom": @"bubble.right.fill", @"bubble_edit": @"paintpalette",
            @"sounds": @"speaker.wave.2", @"app_icon": @"app.badge",
            @"nav_bar": @"squares.below.rectangle", @"toggleLanguage": @"character.bubble",
            @"block_ads": @"nosign", @"square_avatars": @"person.crop.square", @"initials_nopic": @"a.circle", @"aw_tab": @"dock.rectangle", @"hide_metaai": @"wand.and.stars", @"notif_tone": @"bell.badge", @"keep_awake": @"bolt.circle", @"focus_mode": @"moon.circle", @"reminders": @"bell.and.waveform",
            // Ubicación
            @"fake_location": @"mappin.and.ellipse", @"fake_route": @"location.north.line", @"fake_place": @"map", @"route_edit": @"arrow.triangle.turn.up.right.diamond",
            @"saved_locations": @"bookmark", @"location_history": @"clock.arrow.circlepath",
            // Contactos
            @"fake_contact": @"person.crop.circle.badge.questionmark", @"online_ring": @"person.crop.circle.badge.checkmark",
            // Almacenamiento
            @"auto_clean": @"sparkles",
            // Avanzado
            @"background_mode": @"bolt.horizontal", @"wake_move": @"location.circle", @"wake_log": @"moon.zzz", @"open_links": @"link",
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
            T(L(@"Audios sin micrófono azul", @"Listen audio silently"), L(@"No avisa que escuchaste la nota de voz", @"Won't tell them you played it"), @"hide_audio_mic", NO),
            T(L(@"Modo Fantasma", @"Ghost Mode"), L(@"Toda la privacidad de golpe", @"All privacy at once"), @"ghost_mode", YES),
            T(L(@"Leer sin marcar", @"Read without marking"), L(@"Mantén presionado un chat en la lista: lo abres y sigue como no leído", @"Hold a chat in the list: open it and it stays unread"), @"quiet_read", NO),
            BS(L(@"Disponibilidad programada", @"Scheduled availability"), AZAScheduleText() ?: L(@"Ocultarte solo a ciertas horas", @"Hide only at certain times"), @"scheduled_avail"),
            BS(L(@"Excepciones por contacto", @"Per-contact exceptions"), L(@"A quién sí le muestras el visto azul", @"Who does see your blue ticks"), @"exceptions"),
        ]),
        S(L(@"Estados", @"Status"), @"circle.dashed", @[
            T(L(@"Ver sin que se note", @"View without a trace"), nil, @"status_stealth", NO),
            T(L(@"Descargar estados", @"Download status"), L(@"Con la flecha que sale al ver un estado", @"With the arrow shown while viewing a status"), @"status_download", NO),
            T(L(@"Guardar estados vencidos", @"Keep expired status"), L(@"Guarda solo cada estado que ves", @"Automatically keeps each status you view"), @"status_keep", NO),
            B(L(@"Estados guardados", @"Saved status"), @"status_saved"),
            T(L(@"Bloquear anuncios de Meta", @"Block Meta ads"), L(@"En estados y canales", @"In status and channels"), @"block_ads", NO),
            T(L(@"Aro de vidrio", @"Glass ring"), L(@"En las fotos y en las tarjetas de estados", @"On photos and status cards"), @"status_ring", NO),
            T(L(@"Canales apilados", @"Stacked channels"), L(@"Con un botón para desplegarlos", @"With a button to expand them"), @"channels_stack", NO),
            T(L(@"Novedades en cuadrícula", @"Status grid"), L(@"Tarjetas de tres en tres, hacia abajo", @"Cards in rows of three"), @"status_grid", NO),
            T(L(@"Estados arriba en Chats", @"Status above Chats"), L(@"Tarjetas debajo del buscador", @"Cards below the search bar"), @"status_tray", NO),
            T(L(@"Ponerlos arriba del buscador", @"Put them above the search bar"), L(@"Cuadritos pequeños, junto al título", @"Small cards, next to the title"), @"status_tray_top", NO),
        ]),
        S(L(@"Mensajes", @"Messages"), @"message", @[
            BS(L(@"Te esperan", @"Waiting for you"), L(@"A quién no le has contestado todavía", @"Who you haven't replied to yet"), @"waiting"),
            T(L(@"Más chats fijos", @"More pinned chats"), L(@"Los que quieras, en una fila de fotos arriba de Chats", @"As many as you like, in a row of photos above Chats"), @"more_pins", NO),
            BS(L(@"Elegir mis chats fijos", @"Choose my pinned chats"), AZAPinsCount() ? [NSString stringWithFormat:L(@"Ahora: %lu", @"Now: %lu"), (unsigned long)AZAPinsCount()] : nil, @"pins_list"),
            BS(L(@"Cápsula del tiempo", @"Time capsule"), L(@"Escribe hoy un mensaje que se abre otro día", @"Write a message today that opens another day"), @"time_capsule"),
            T(L(@"Ver mensajes eliminados", @"See deleted messages"), nil, @"anti_revoke", NO),
            T(L(@"Guardar vistas una vez", @"Save view-once"), nil, @"view_once", NO),
            T(L(@"Ocultar \"Reenviado\"", @"Hide \"Forwarded\""), L(@"Solo en tu teléfono", @"Only on your phone"), @"hide_forwarded", NO),
            T(L(@"Reenviar sin etiqueta", @"Forward without label"), L(@"A la otra persona no le sale \"Reenviado\"", @"The other person won't see \"Forwarded\""), @"forward_no_label", NO),
            T(L(@"Confirmar antes de llamar", @"Confirm before calling"), nil, @"confirm_call", NO),
            T(L(@"Confirmar nota de voz", @"Confirm voice note"), L(@"Al soltar el micrófono puedes oírla, borrarla o enviarla", @"When you release the mic you can play, delete or send it"), @"confirm_voice", NO),
            T(L(@"Confirmar sticker", @"Confirm sticker"), L(@"Pregunta antes de enviarlo", @"Asks before sending it"), @"confirm_sticker", NO),
            T(L(@"Deshacer envío", @"Undo send"), L(@"Unos segundos para arrepentirte antes de que salga", @"A few seconds to change your mind before it goes out"), @"undo_send", NO),
            BS(L(@"Segundos para deshacer", @"Seconds to undo"), [NSString stringWithFormat:L(@"Ahora: %ld", @"Now: %ld"), (long)AZAUndoSecs()], @"undo_secs"),
            T(L(@"Palabras clave", @"Keywords"), L(@"Te aviso si las dicen en un grupo silenciado", @"Alerts you if they're said in a muted group"), @"keywords", NO),
            BS(L(@"Elegir las palabras", @"Choose the words"), AZAWordList().count ? [AZAWordList() componentsJoinedByString:@", "] : nil, @"keyword_list"),
            T(L(@"Pendientes en chat", @"Chat to-dos"), L(@"Deja presionado el nombre del contacto para anotar", @"Long-press the contact name to add a note"), @"chat_notes", NO),
            B(L(@"Mis pendientes", @"My to-dos"), @"notes_list"),
            T(L(@"Respuestas rápidas", @"Quick replies"), L(@"Escribe /palabra y un espacio", @"Type /word and a space"), @"quick_replies", NO),
            B(L(@"Editar respuestas rápidas", @"Edit quick replies"), @"quick_list"),
            T(L(@"Respuestas automáticas", @"Auto replies"), nil, @"auto_reply", NO),
            T(L(@"Traducir al enviar", @"Translate before sending"), L(@"Mantén presionado el botón de enviar y elige el idioma", @"Hold the send button and pick a language"), @"translator", NO),
            T(L(@"Traducir lo que te llega", @"Translate what you receive"), L(@"Solo, en los chats que elijas, o a mano manteniendo el mensaje", @"By itself in the chats you pick, or by holding a message"), @"auto_translate", NO),
            T(L(@"Ampliar límite de reenvío", @"Raise forward limit"), L(@"Hasta 20 chats a la vez", @"Up to 20 chats at once"), @"unlimited_forward", NO),
            BS(L(@"Estadísticas del chat", @"Chat statistics"), L(@"Cuántos mensajes, de quién y a qué horas", @"How many messages, from whom and when"), @"chat_stats"),
            T(L(@"Autodestruir sin aviso", @"Self-destruct, no notice"), nil, @"self_destruct", NO),
        ]),
        S(L(@"Multimedia", @"Media"), @"photo.on.rectangle", @[
            T(L(@"Enviar siempre en HD", @"Always send in HD"), L(@"Fotos y videos", @"Photos and videos"), @"always_hd", NO),
            T(L(@"Enviar sin comprimir", @"Send uncompressed"), L(@"El archivo original, llega como documento", @"The original file, arrives as a document"), @"send_original", NO),
            T(L(@"Grabar llamadas", @"Record calls"), L(@"Suena un pitido suave para avisar", @"A soft beep lets the other person know"), @"call_rec", NO),
            B(L(@"Llamadas grabadas", @"Recorded calls"), @"calls_list"),
            BS(L(@"Visor de archivos", @"File viewer"), L(@"Lo que hay en tus chats, por tipo y tamaño", @"What's in your chats, by type and size"), @"file_viewer"),
            T(L(@"Burbuja de chat flotante", @"Floating chat bubble"), nil, @"chat_bubble", NO),
        ]),
        S(L(@"Seguridad", @"Security"), @"lock", @[
            T(L(@"Bloqueo con Face ID", @"Face ID lock"), nil, @"faceid", NO),
            T(L(@"Desenfocar al salir", @"Blur on exit"), nil, @"blur_on_exit", NO),
            T(L(@"Bloquear capturas", @"Block screenshots"), L(@"WhatsApp no sale en capturas ni grabaciones", @"WhatsApp won't show in screenshots or recordings"), @"block_screenshots", NO),
            T(L(@"Protección anti-detección", @"Anti-detection"), nil, @"antidetect", YES),
            T(L(@"Modo pánico por gesto", @"Panic gesture"), L(@"Agita el iPhone y WhatsApp se cierra", @"Shake the iPhone and WhatsApp closes"), @"panic_gesture", YES),
            T(L(@"Modo invitado", @"Guest mode"), L(@"Mantén presionado un chat en la lista y préstalo: solo se abre ese", @"Hold a chat in the list and lend it: only that one opens"), @"guest_mode", NO),
            B(L(@"Prestar un chat ahora", @"Lend a chat now"), @"guest_now"),
            T(L(@"Enlaces peligrosos", @"Dangerous links"), L(@"Aviso rojo en el mensaje, y te pregunta antes de abrirlos", @"Red warning on the message, and asks before opening them"), @"bad_links", NO),
            T(L(@"Foto a quien falle el acceso", @"Photo on failed unlock"), L(@"Con la cámara de enfrente; te aviso al entrar", @"With the front camera; I'll tell you when you get in"), @"intruder_photo", NO),
            B(L(@"Intentos de entrar", @"Unlock attempts"), @"intruder_list"),
            B(L(@"Borrado de emergencia", @"Emergency wipe"), @"emergency_wipe"),
            T(L(@"Ocultar contenido en notificaciones", @"Hide notification content"), L(@"Se ve quién escribe, no el mensaje", @"Shows who, not the message"), @"hide_notif_content", NO),
        ]),
        S(L(@"Notificaciones", @"Notifications"), @"bell.badge", @[
            B(L(@"Tono de notificación", @"Notification tone"), @"notif_tone"),
            B(L(@"Mantener activo", @"Keep active"), @"keep_awake"),
            B(L(@"Modo concentración", @"Focus mode"), @"focus_mode"),
        ]),
        S(L(@"Recordatorios", @"Reminders"), @"bell.and.waveform", @[
            B(L(@"Cumpleaños, clientes y tareas", @"Birthdays, clients and tasks"), @"reminders"),
        ]),
        S(L(@"Apariencia", @"Appearance"), @"paintpalette", @[
            T(L(@"Avatares cuadrados", @"Square avatars"), L(@"En Chats, Llamadas y tu perfil", @"In Chats, Calls and your profile"), @"square_avatars", YES),
            T(L(@"Iniciales en contactos sin foto", @"Initials for contacts without photo"), L(@"Pinta un avatar con iniciales y color", @"Colored initials avatar"), @"initials_nopic", YES),
            T(L(@"AW en la barra de abajo", @"AW in the bottom bar"), L(@"Abre este menú y quita el botón flotante", @"Opens this menu and removes the floating button"), @"aw_tab", NO),
            T(L(@"Ocultar Meta AI", @"Hide Meta AI"), L(@"Quita el botón flotante de Meta AI de los chats", @"Removes the Meta AI floating button from chats"), @"hide_metaai", NO),
            B(L(@"Personalizar barra inferior", @"Customize bottom bar"), @"nav_bar"),
            B(L(@"Fuentes", @"Fonts"), @"fonts"),
            B(L(@"Tamaño de letra", @"Text size"), @"text_size"),
            B(L(@"Temas y colores", @"Themes & colors"), @"themes"),
            T(L(@"Ver el tema en todas partes", @"Show the theme everywhere"), L(@"El tema de WhatsApp también en Chats, Novedades, Llamadas y Tú", @"WhatsApp's theme in Chats, Updates, Calls and You too"), @"theme_all", NO),
            BS(L(@"Fuerza del fondo", @"Background strength"), [@[L(@"Ahora: normal", @"Now: normal"), L(@"Ahora: suave", @"Now: soft"), L(@"Ahora: fuerte", @"Now: strong")] objectAtIndex:MIN(2, MAX(0, [NSUserDefaults.standardUserDefaults integerForKey:@"aza_wall_veil"]))], @"theme_veil"),
            T(L(@"Efecto al enviar", @"Send effect"), L(@"Cae confeti, corazones, globos o destellos con 🎉 ❤️ 🎈 ✨", @"Confetti, hearts, balloons or sparkles fall with 🎉 ❤️ 🎈 ✨"), @"send_fx", NO),
            T(L(@"Burbujas a tu gusto", @"Bubbles your way"), L(@"Cambia el color de tus mensajes y el redondeo de las esquinas", @"Change your messages' color and corner roundness"), @"bubble_custom", NO),
            B(L(@"Personalizar burbujas", @"Customize bubbles"), @"bubble_edit"),
            BS(L(@"Tema por chat", @"Per-chat theme"), L(@"Colores y fondo distintos para cada quien", @"Different colors and wallpaper for each chat"), @"theme_per_chat"),
            BS(L(@"Sonidos", @"Sounds"), L(@"Al enviar y al recibir en un chat", @"When sending and receiving in a chat"), @"sounds"),
            B(L(@"Icono de la app", @"App icon"), @"app_icon"),
            B(L(@"Idioma: ", @"Language: "), @"toggleLanguage"),
        ]),
        S(L(@"Ubicación", @"Location"), @"location", @[
            T(L(@"Ubicación falsa fija", @"Fixed fake location"), AZAFakeState(@"fake_location"), @"fake_location", NO),
            B(L(@"Elegir el lugar", @"Choose the place"), @"fake_place"),
            T(L(@"Ruta falsa en tiempo real", @"Live fake route"), AZAFakeState(@"fake_route"), @"fake_route", NO),
            B(L(@"Elegir la ruta", @"Choose the route"), @"route_edit"),
            B(L(@"Ubicaciones guardadas", @"Saved locations"), @"saved_locations"),
            B(L(@"Historial de ubicaciones", @"Location history"), @"location_history"),
        ]),
        S(L(@"Contactos", @"Contacts"), @"person.crop.circle", @[
            T(L(@"Resaltar a quien está en línea", @"Highlight who is online"), L(@"No sale si ocultas tu \"en línea\"", @"Won't show if you hide your \"online\""), @"online_ring", NO),
            B(L(@"Contacto falso", @"Fake contact"), @"fake_contact"),
        ]),
        S(L(@"Respaldo", @"Backup"), @"arrow.clockwise.icloud", @[]),        // pantalla propia: AZABackupController
        S(L(@"Almacenamiento", @"Storage"), @"internaldrive", @[
            // Tiene pantalla propia (AZAStorageController); aquí solo queda la llave para exportar los ajustes
            T(L(@"Limpieza automática", @"Auto clean"), nil, @"auto_clean", YES),
        ]),
        S(L(@"Avanzado", @"Advanced"), @"gearshape", @[
            T(L(@"Revisar con WhatsApp cerrado", @"Check while WhatsApp is closed"), AZAAwakeText() ?: L(@"iOS lo despierta a ratos para ver si hay mensajes", @"iOS wakes it up now and then to look for messages"), @"background_mode", NO),
            T(L(@"Despertarlo también al moverte", @"Wake it up when you move too"), L(@"Cuando cambias de lugar, unos 500 metros. No guarda dónde estás", @"When you change places, about 500 meters. It doesn't save where you are"), @"wake_move", NO),
            BS(L(@"Qué lo despierta", @"What wakes it up"), L(@"Cuántas veces, a qué hora y por qué", @"How many times, when and why"), @"wake_log"),
            T(L(@"Abrir links en WhatsApp", @"Open links in WhatsApp"), L(@"Sin saltar a Safari", @"Without jumping to Safari"), @"open_links", YES),
            T(L(@"Guardar estados borrados", @"Keep deleted status"), L(@"Siguen visibles hasta que vencen", @"Stay visible until they expire"), @"save_deleted_status", NO),
            B(L(@"Escribir a número sin guardar", @"Message unsaved number"), @"write_unsaved"),
            B(L(@"Buscar actualización", @"Check for update"), @"auto_update"),
            T(L(@"Avisar de novedades al abrir", @"Notify updates on open"), nil, @"update_auto", YES),
            B(L(@"Centro de avisos AZA", @"AZA news center"), @"aza_news"),
        ]),
        S(@"AZA", @"info.circle", @[
            B(L(@"Desarrollado por AZA", @"Developed by AZA"), @"openWeb"),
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
    if ([self isRoot]) {
        self.tableView.tableHeaderView = [AZAProfileView headerForWidth:self.view.bounds.size.width];     // tu perfil
        self.navigationItem.titleView = [UIView new];
    }
    [AZATheme styleTable:self.tableView];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 64, 0, 16);
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 0;
}

- (void)refreshTitle {
    self.title = [self isRoot] ? @"AZAWhats" : self.sections[self.categoryIndex].header;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    AZAFontsSetMenuOpen(YES);     // el menú se ve parejo, sin el tamaño custom
    [self buildModel];            // por si cambió el idioma dentro de una categoría
    [self refreshTitle];
    if ([self isRoot]) [(AZAProfileView *)self.tableView.tableHeaderView reload];
    [self.tableView reloadData];
}
static NSDate *gLastCheck = nil;         // última revisión automática que sí llegó a contestar
static int gDeclined = 0;                // versión a la que dijo "Ahora no"
static NSDate *gDeclinedAt = nil;

// Config que el bot deja DENTRO de la app al firmar (aza_update.json: base + token
// del cliente). Si existe, el updater pasa por el bot (que re-firma con el
// certificado de cada quien); si no, usa GitHub como siempre. Se lee una sola vez.
static NSDictionary *AZABotConfig(void) {
    static NSDictionary *cfg = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *p = [[NSBundle mainBundle] pathForResource:@"aza_update" ofType:@"json"];
        NSData *d = p ? [NSData dataWithContentsOfFile:p] : nil;
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:[NSDictionary class]]
            && [j[@"base"] isKindOfClass:[NSString class]]
            && [j[@"token"] isKindOfClass:[NSString class]]) cfg = j;
    });
    return cfg;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    AZAFontsSetMenuOpen(NO);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Aviso automático de novedades (silencioso: solo avisa si hay algo nuevo), cada
    // vez que se abre el menú. Antes era una sola vez mientras WhatsApp siguiera
    // abierto: si la versión salía después, ya no avisaba hasta cerrarlo por completo.
    if ([self isRoot] && [[NSUserDefaults standardUserDefaults] boolForKey:@"update_auto"]
        && (!gLastCheck || -gLastCheck.timeIntervalSinceNow > 30)) {
        gLastCheck = [NSDate date];
        [self azaCheckUpdate:YES];
    }
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return [self isRoot] ? [self rootCards].count : 1;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return [self isRoot] ? [self rootCards][s].count : self.sections[self.categoryIndex].rows.count;
}

// Espacio entre tarjetas igual al de WhatsApp (35 pt), sin títulos
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s == 0 ? 12 : 35; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }

// Fila de la pantalla principal: icono, nombre y cuántas opciones hay activas
- (UITableViewCell *)categoryCell:(AZASection *)sec {
    AZACell *cell = [AZACell new];
    cell.title.text = sec.header;
    NSInteger on = 0;
    for (AZARow *r in sec.rows)
        if (r.type == AZARowToggle && !AZAPending(r.key) && AZAPrefSet(r.key)) on++;
    cell.value.text = on ? [NSString stringWithFormat:@"%ld", (long)on] : nil;
    [cell setSymbol:sec.icon];
    [cell showArrow];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if ([self isRoot]) return [self categoryCell:self.sections[[self categoryAt:ip]]];
    AZARow *row = [self rowAt:ip.row];

    AZACell *cell = [AZACell new];
    cell.title.text = row.title;
    cell.sub.text = row.subtitle;
    cell.sub.hidden = (row.subtitle.length == 0);
    [cell setSymbol:AZAIconFor(row.key)];

    if (AZAPending(row.key)) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.title.textColor = [UIColor secondaryLabelColor];
        cell.icon.tintColor = [UIColor secondaryLabelColor];
        cell.value.font = [UIFont systemFontOfSize:13];
        cell.value.text = [AZATheme t:@"Próximamente" en:@"Coming soon"];
        return cell;
    }
    if (row.type == AZARowToggle) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [UISwitch new];
        sw.on = AZAPrefSet(row.key);
        // Con el Modo Fantasma prendido, sus opciones se ven activas y fijas
        sw.enabled = !([[NSUserDefaults standardUserDefaults] boolForKey:@"ghost_mode"]
                       && [AZAGhostKeys() containsObject:row.key]);
        sw.onTintColor = [AZATheme accent];
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        [cell showArrow];
        if ([row.key isEqualToString:@"toggleLanguage"]) {
            cell.title.text = [row.title stringByAppendingString:
                [[AZATheme language] isEqualToString:@"en"] ? @"English" : @"Español"];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if ([self isRoot]) {
        // Respaldo y Almacenamiento tienen pantalla propia. Se identifican por su nombre
        // (no por un índice fijo) para no romperse al agregar o reordenar secciones.
        NSInteger cat = [self categoryAt:ip];
        NSString *header = (cat >= 0 && cat < (NSInteger)self.sections.count) ? self.sections[cat].header : nil;
        if ([header isEqualToString:[AZATheme t:@"Respaldo" en:@"Backup"]]) { [self azaPush:[AZABackupController new]]; return; }
        if ([header isEqualToString:[AZATheme t:@"Almacenamiento" en:@"Storage"]]) { [self azaPush:[AZAStorageController new]]; return; }
        AZASettingsController *vc = [AZASettingsController new];
        vc.categoryIndex = cat;
        [self azaPush:vc];
        return;
    }
    AZARow *row = [self rowAt:ip.row];
    if (row.type != AZARowButton || AZAPending(row.key)) return;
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
    [[NSNotificationCenter defaultCenter] postNotificationName:kAZAPrefChanged object:row.key];
    static NSSet *needsRestart;
    if (!needsRestart) needsRestart = [NSSet setWithArray:@[@"status_grid", @"status_tray", @"status_tray_top", @"theme_all", @"auto_translate", @"background_mode", @"wake_move"]];
    if ([needsRestart containsObject:row.key]) [self showRestartBar];
    if ([row.key isEqualToString:@"status_grid"]) {
        [self alert:nil message:[AZATheme t:@"Cierra WhatsApp por completo y vuelve a abrirlo para ver el cambio en Novedades."
                                         en:@"Fully close WhatsApp and open it again to see the change in Updates."]];
    }
    if ([row.key isEqualToString:@"status_tray_top"]) {
        [self alert:nil message:[AZATheme t:@"Cierra WhatsApp por completo y vuelve a abrirlo para ver el cambio en Chats. Debe estar prendido \"Estados arriba en Chats\"."
                                         en:@"Fully close WhatsApp and open it again to see the change in Chats. \"Status above Chats\" must be on."]];
    }
    if (sw.on && [row.key isEqualToString:@"call_rec"]) {
        [self alert:[AZATheme t:@"Se grabarán tus llamadas" en:@"Your calls will be recorded"]
            message:[AZATheme t:@"Mientras esté prendido, cada llamada se graba sola y queda en \"Llamadas grabadas\".\n\nAl empezar, y luego cada 15 segundos, suena un pitido suave que también oye la otra persona. En algunos lugares la ley pide además avisar de palabra."
                             en:@"While this is on, every call is recorded and saved in \"Recorded calls\".\n\nAt the start, and then every 15 seconds, a soft beep plays that the other person hears too. In some places the law also requires telling them."]];
    }
    if (sw.on && [@[@"fake_location", @"fake_route"] containsObject:row.key]) {
        BOOL route = [row.key isEqualToString:@"fake_route"], ready = AZAFakeReady(row.key);
        if (ready) {                                              // una apaga a la otra
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:route ? @"fake_location" : @"fake_route"];
            if (route) AZAFakeRestart();
            [[NSNotificationCenter defaultCenter] postNotificationName:kAZAPrefChanged object:row.key];
        } else {                                                  // primero hay que elegir; ahí mismo se prende
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:row.key];
            [self azaPush:route ? [AZARouteController new] : AZAFakePlaceScreen()];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self buildModel]; [self.tableView reloadData]; });
    }
    if ([row.key isEqualToString:@"theme_all"]) {
        [self alert:[AZATheme t:@"Cierra y vuelve a abrir WhatsApp" en:@"Close and reopen WhatsApp"]
            message:sw.on ? [AZATheme t:@"El tema se elige en los ajustes de WhatsApp › Chats › Tema del chat. Si no has elegido ninguno, se ve el fondo normal de los chats." en:@"The theme is chosen in WhatsApp settings › Chats › Chat theme. If you haven't picked one, the normal chat background is used."]
                          : [AZATheme t:@"Así las pantallas vuelven a su color normal." en:@"That puts the screens back to their normal color."]];
    }
    if (sw.on && [row.key isEqualToString:@"more_pins"] && !AZAPinsCount()) [self pins_list];
    if (sw.on && [row.key isEqualToString:@"keywords"]) {
        AZAAskAlerts(^(BOOL ok) {
            if (!ok) [self alert:[AZATheme t:@"Faltan las notificaciones" en:@"Notifications are off"] message:[AZATheme t:@"Dale permiso a WhatsApp en Ajustes para que pueda avisarte." en:@"Allow them for WhatsApp in Settings so it can alert you."]];
            else if (!AZAWordList().count) [self keyword_list];
        });
    }
    if ([row.key isEqualToString:@"auto_translate"]) {
        [self alert:sw.on ? [AZATheme t:@"Cierra y vuelve a abrir WhatsApp" en:@"Close and reopen WhatsApp"] : nil
            message:sw.on ? [AZATheme t:@"Después, en el chat que quieras: toca el nombre arriba › Traducir mensajes, elige el idioma y préndelo. Desde ahí se traduce solo lo que llegue.\n\nPara un solo mensaje: mantenlo presionado › Traducir.\n\nLo automático necesita iOS 26."
                                             en:@"Then, in the chat you want: tap the name at the top › Translate messages, pick the language and turn it on. From there, what arrives is translated by itself.\n\nFor a single message: hold it › Translate.\n\nThe automatic part needs iOS 26."]
                          : [AZATheme t:@"Se apaga al cerrar y volver a abrir WhatsApp." en:@"It turns off when you close and reopen WhatsApp."]];
    }
    if (sw.on && [row.key isEqualToString:@"guest_mode"]) {
        [self alert:[AZATheme t:@"Cómo se usa" en:@"How it works"]
            message:[AZATheme t:@"En la lista, mantén presionado un chat › Prestar solo este chat. Se puede leer, escribir y ver sus fotos; nada más. Para salir pide tu Face ID.\n\nSi tampoco quieres que salgan de WhatsApp a otra app, usa además Acceso Guiado (Ajustes › Accesibilidad)."
                             en:@"In the list, hold a chat › Lend only this chat. They can read, write and see its photos; nothing else. Leaving asks for your Face ID.\n\nIf you also don't want them to leave WhatsApp for another app, use Guided Access too (Settings › Accessibility)."]];
    }
    if (sw.on && [row.key isEqualToString:@"wake_move"]) {
        if (!AZAPrefSet(@"background_mode")) {                    // van juntas
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"background_mode"];
            [[NSNotificationCenter defaultCenter] postNotificationName:kAZAPrefChanged object:@"background_mode"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self buildModel]; [self.tableView reloadData]; });
        }
        AZAMoveAsk(^(BOOL ok) {
            if (!ok) [self alert:[AZATheme t:@"Falta el permiso \"Siempre\"" en:@"The \"Always\" permission is missing"]
                         message:[AZATheme t:@"iOS solo despierta a WhatsApp al moverte si tiene la ubicación en \"Siempre\": Ajustes del iPhone › Apps › WhatsApp › Ubicación."
                                          en:@"iOS only wakes WhatsApp when you move if its location is set to \"Always\": iPhone Settings › Apps › WhatsApp › Location."]];
        });
    }
    if (sw.on && [row.key isEqualToString:@"background_mode"]) {
        BOOL can = UIApplication.sharedApplication.backgroundRefreshStatus == UIBackgroundRefreshStatusAvailable;
        [self alert:can ? [AZATheme t:@"iOS decide cuándo" en:@"iOS decides when"] : [AZATheme t:@"Falta un permiso" en:@"A permission is missing"]
            message:can ? [AZATheme t:@"Sal de WhatsApp normal, sin cerrarlo deslizando hacia arriba: si lo cierras así, iOS ya no lo despierta. En \"Qué lo despierta\" verás cuántas veces lo hizo."
                                           en:@"Leave WhatsApp normally, without swiping it away: if you do, iOS won't wake it up. You'll see how many times it did in \"What wakes it up\"."]
                        : [AZATheme t:@"Préndelo en Ajustes del iPhone › General › Actualización en segundo plano, y ahí también en WhatsApp." en:@"Turn it on in iPhone Settings › General › Background App Refresh, and for WhatsApp there too."]];
    }
    if (sw.on && [row.key isEqualToString:@"intruder_photo"]) {
        AZAIntruderAsk(^(BOOL ok) {
            if (!ok) {
                [sw setOn:NO animated:YES];
                [[NSUserDefaults standardUserDefaults] setBool:NO forKey:row.key];
                [self alert:[AZATheme t:@"Falta el permiso de cámara" en:@"Camera permission needed"]
                    message:[AZATheme t:@"Dáselo a WhatsApp en Ajustes del iPhone › Apps › WhatsApp › Cámara, y vuelve a prenderlo."
                                     en:@"Allow it for WhatsApp in iPhone Settings › Apps › WhatsApp › Camera, then turn this on again."]];
            } else if (!AZAPrefSet(@"faceid"))
                [self alert:[AZATheme t:@"Prende también \"Bloqueo con Face ID\"" en:@"Turn on \"Face ID lock\" too"]
                    message:[AZATheme t:@"La foto se toma cuando alguien no pasa ese bloqueo." en:@"The photo is taken when someone fails that lock."]];
        });
    }
    // WhatsApp solo entrega el "en línea" de otros a quien también muestra el suyo
    if (sw.on && [@[@"online_ring", @"hide_online", @"ghost_mode"] containsObject:row.key]
        && AZAPrefOn(@"online_ring") && AZAPrefOn(@"hide_online")) {
        [self alert:[AZATheme t:@"No podrás ver quién está en línea" en:@"You won't see who is online"]
            message:[AZATheme t:@"WhatsApp solo te dice quién está en línea si tú también apareces en línea. Para verlo, apaga \"Ocultar en línea\" y el Modo Fantasma."
                             en:@"WhatsApp only tells you who is online if you also appear online. To see it, turn off \"Hide online\" and Ghost Mode."]];
    }
    if ([row.key isEqualToString:@"ghost_mode"]) {
        // después de la animación del interruptor
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
    }
}

#pragma mark - Actions

- (void)toggleLanguage {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"Idioma" en:@"Language"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *codes = @[@"es", @"en"];        // para sumar francés u otro: agregar su código aquí y las traducciones
    NSArray *names = @[@"Español", @"English"];
    NSString *cur = [AZATheme language];
    for (NSInteger i = 0; i < (NSInteger)codes.count; i++) {
        NSString *code = codes[i];
        NSString *name = [code isEqualToString:cur] ? [names[i] stringByAppendingString:@"  ✓"] : names[i];
        [a addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [AZATheme setLanguage:code];
            [self buildModel]; [self refreshTitle]; [self.tableView reloadData];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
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
- (void)aza_news    { [self azaPush:[AZANewsController new]]; }
- (void)scheduled_avail { [self azaPush:[AZAScheduleController new]]; }
- (void)exceptions   { [self azaPush:[AZAExceptionsController new]]; }
- (void)chat_stats   { [self azaPush:[AZAStatsController new]]; }
- (void)file_viewer  { [self azaPush:[AZAFilesController new]]; }
- (void)sounds       { [self azaPush:[AZASoundsController new]]; }
// WhatsApp ya sabe poner un tema a cada chat (colores, burbujas y fondo): se elige el chat y se abre su pantalla
- (void)theme_per_chat {
    Class c = NSClassFromString(@"WAChatThemeViewController");
    SEL make = NSSelectorFromString(@"initWithChatSession:userContext:"), x = NSSelectorFromString(@"setDisplayCloseButton:");
    id ctx = AZAWAContext();
    if (![c instancesRespondToSelector:make] || !ctx) {
        AZALog(@"🎨 tema por chat: esta versión de WhatsApp es distinta");
        [self alert:[AZATheme t:@"No disponible" en:@"Not available"] message:[AZATheme t:@"Esta versión de WhatsApp lo maneja distinto." en:@"This WhatsApp version handles it differently."]];
        return;
    }
    [AZAChatPicker from:self title:[AZATheme t:@"¿A qué chat?" en:@"Which chat?"] groups:YES pick:^(AZAChat *chat) {
        if (!chat.session) return;
        UIViewController *v = ((id (*)(id, SEL, id, id))objc_msgSend)([c alloc], make, chat.session, ctx);
        if (![v isKindOfClass:UIViewController.class]) return;
        if ([v respondsToSelector:x]) ((void (*)(id, SEL, BOOL))objc_msgSend)(v, x, YES);
        Class own = NSClassFromString(@"WANavigationController");        // la de WhatsApp: su pantalla cuenta con ella
        if (![own isSubclassOfClass:UINavigationController.class]) own = UINavigationController.class;
        [self presentViewController:[[own alloc] initWithRootViewController:v] animated:YES completion:nil];
    }];
}
- (void)waiting      { [self azaPush:[AZAWaitingController new]]; }
- (void)time_capsule { [self azaPush:[AZACapsulesController new]]; }
- (void)theme_veil {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"¿Qué tanto se ve la imagen?" en:@"How visible is the picture?"]
        message:[AZATheme t:@"Solo cuenta si tu tema tiene una foto de fondo." en:@"Only matters if your theme has a photo background."] preferredStyle:UIAlertControllerStyleAlert];
    NSArray *o = @[@[@1, [AZATheme t:@"Suave" en:@"Soft"]], @[@0, @"Normal"], @[@2, [AZATheme t:@"Fuerte" en:@"Strong"]]];
    for (NSArray *x in o) [a addAction:[UIAlertAction actionWithTitle:x[1] style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        [[NSUserDefaults standardUserDefaults] setObject:x[0] forKey:@"aza_wall_veil"];
        AZAWallRefresh();
        [self buildModel]; [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)wake_log     { [self azaPush:[AZAWakesController new]]; }
- (void)bubble_edit  { [self azaPush:[AZABubblesController new]]; }
- (void)notif_tone   { [self azaPush:[AZANotifSoundController new]]; }
- (void)keep_awake   { [self azaPush:[AZAKeepAwakeController new]]; }
- (void)focus_mode   { [self azaPush:[AZAFocusController new]]; }
- (void)reminders    { [self azaPush:[AZARemindersController new]]; }
- (void)fake_contact { [self azaPush:[AZAFakeContactsController new]]; }
- (void)pins_list    { [self azaPush:[AZAPinsController new]]; }
- (void)keyword_list { [self azaPush:[AZAWordsController new]]; }
- (void)undo_secs {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[AZATheme t:@"¿Cuánto tiempo para arrepentirte?" en:@"How long to change your mind?"] message:nil preferredStyle:UIAlertControllerStyleAlert];
    for (NSNumber *n in @[@3, @5, @10])
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:[AZATheme t:@"%@ segundos" en:@"%@ seconds"], n] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [[NSUserDefaults standardUserDefaults] setObject:n forKey:@"aza_undo_secs"];
            [self buildModel]; [self.tableView reloadData];
        }]];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Cancelar" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)guest_now {
    [AZAChatPicker from:self title:[AZATheme t:@"¿Qué chat vas a prestar?" en:@"Which chat will you lend?"] groups:YES pick:^(AZAChat *c) { AZAGuestStart(c.jid, c.other); }];
}
- (void)intruder_list { [self azaPush:AZAIntruderGallery()]; }
- (void)fake_place   { [self azaPush:AZAFakePlaceScreen()]; }
- (void)route_edit   { [self azaPush:[AZARouteController new]]; }
- (void)saved_locations { [self azaPush:[AZASavedPlacesController new]]; }
- (void)location_history { [self azaPush:[AZAPlaceHistoryController new]]; }
- (void)nav_bar      { [self azaPush:[AZATabsController new]]; }
- (void)status_saved { [self azaPush:[AZAStatusVaultController new]]; }
- (void)calls_list   { [self azaPush:[AZACallsController new]]; }
- (void)notes_list  { [self azaPush:[AZANotesController new]]; }
- (void)quick_list  { [self azaPush:[AZAQuickController new]]; }

#pragma mark - Respaldo de ajustes

+ (NSArray<NSString *> *)toggleKeys {
    AZASettingsController *me = [AZASettingsController new];
    [me buildModel];
    NSMutableArray *k = [NSMutableArray array];
    for (AZASection *s in me.sections)
        for (AZARow *r in s.rows) if (r.type == AZARowToggle) [k addObject:r.key];
    return k;
}

- (void)aza_log     { [self azaPush:[AZALogController new]]; }

#pragma mark - Buscar actualización

- (void)auto_update { [self azaCheckUpdate:NO]; }   // manual: siempre avisa el resultado

// Pantalla que está a la vista: el menú raíz puede haber quedado detrás de una categoría.
- (UIViewController *)azaTop {
    UIViewController *v = self.navigationController.topViewController ?: self;
    while (v.presentedViewController && !v.presentedViewController.isBeingDismissed) v = v.presentedViewController;
    return v;
}

// silent=YES => solo avisa si hay una versión nueva (no molesta si ya está al día).
- (void)azaCheckUpdate:(BOOL)silent {
    NSDictionary *bot = AZABotConfig();
    if (bot) { [self azaCheckViaBot:bot silent:silent]; return; }
    [self azaCheckGitHub:silent];
}

// Pregunta al bot: GET {base}/v/{token}/{app} -> {build, manifest, body}.
// El manifest apunta al bot, que sirve el .ipa re-firmado con el certificado
// de ESTE cliente -> instalación OTA de un toque, sin firmar nada a mano.
- (void)azaCheckViaBot:(NSDictionary *)bot silent:(BOOL)silent {
    NSString *app = [bot[@"app"] isKindOfClass:[NSString class]] ? bot[@"app"] : @"azawhats";
    NSString *base = bot[@"base"];
    if ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    NSString *url = [NSString stringWithFormat:@"%@/v/%@/%@", base, bot[@"token"], app];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    [req setValue:@"AZAWhats" forHTTPHeaderField:@"User-Agent"];
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    req.timeoutInterval = 15;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        long code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? (long)[(NSHTTPURLResponse *)resp statusCode] : 0;
        id j = (!err && data && code < 400) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![j isKindOfClass:[NSDictionary class]] || ![j[@"build"] respondsToSelector:@selector(intValue)]) {
            AZALog(@"🔔 aviso: el bot no contestó (%ld); pruebo GitHub", code);
            dispatch_async(dispatch_get_main_queue(), ^{ [self azaCheckGitHub:silent]; });
            return;
        }
        int latest = [j[@"build"] intValue];
        NSString *manifest = [j[@"manifest"] isKindOfClass:[NSString class]] ? j[@"manifest"] : nil;
        NSString *body = [j[@"body"] isKindOfClass:[NSString class]] ? j[@"body"] : nil;
        NSString *tag = [NSString stringWithFormat:@"b%d", latest];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self azaFound:tag page:nil body:body manifest:manifest silent:silent];
        });
    }] resume];
}

- (void)azaCheckGitHub:(BOOL)silent {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://api.github.com/repos/Zepeda27/AZAWhats/releases/latest"]];
    [req setValue:@"AZAWhats" forHTTPHeaderField:@"User-Agent"];
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    req.timeoutInterval = 15;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        long code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? (long)[(NSHTTPURLResponse *)resp statusCode] : 0;
        id j = (!err && data && code < 400) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![j isKindOfClass:[NSDictionary class]] || ![j[@"tag_name"] isKindOfClass:[NSString class]]) {
            AZALog(@"🔔 aviso: GitHub no contestó (%ld), probando la otra dirección", code);
            [self azaCheckByPage:silent];
            return;
        }
        // ¿Hay un manifest.plist firmado? => instalación OTA de un toque.
        NSString *manifest = nil;
        for (NSDictionary *as in ([j[@"assets"] isKindOfClass:[NSArray class]] ? j[@"assets"] : @[]))
            if ([[as[@"name"] lowercaseString] isEqualToString:@"manifest.plist"]) { manifest = as[@"browser_download_url"]; break; }
        NSString *body = [j[@"body"] isKindOfClass:[NSString class]] ? j[@"body"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self azaFound:j[@"tag_name"] page:j[@"html_url"] body:body manifest:manifest silent:silent];
        });
    }] resume];
}

// GitHub limita cuántas consultas acepta por hora desde una misma red. La página normal
// no tiene ese límite y redirige a .../releases/tag/b123.
- (void)azaCheckByPage:(BOOL)silent {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://github.com/Zepeda27/AZAWhats/releases/latest"]];
    req.HTTPMethod = @"HEAD";
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    req.timeoutInterval = 15;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *path = resp.URL.path, *tag = resp.URL.lastPathComponent;
        BOOL ok = !err && [path containsString:@"/releases/tag/"] && tag.length;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                AZALog(@"🔔 aviso: sin respuesta tampoco por la página");
                gLastCheck = nil;            // volver a intentar la próxima vez que se abra el menú
                if (!silent) [self alert:[AZATheme t:@"Sin conexión" en:@"No connection"]
                                 message:[AZATheme t:@"No pude revisar ahora. Prueba de nuevo." en:@"Couldn't check now. Try again."]];
                return;
            }
            [self azaFound:tag page:resp.URL.absoluteString body:nil
                  manifest:[NSString stringWithFormat:@"https://github.com/Zepeda27/AZAWhats/releases/download/%@/manifest.plist", tag]
                    silent:silent];
        });
    }] resume];
}

- (void)azaFound:(NSString *)tag page:(NSString *)page body:(NSString *)body manifest:(NSString *)manifestURL silent:(BOOL)silent {
    // tag tipo "b123" -> 123
    int latest = [[tag componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet]
                  componentsJoinedByString:@""].intValue;
    AZALog(@"🔔 aviso: tengo %d, última %d%@", AZA_BUILD, latest, silent ? @"" : @" (a mano)");
    if (latest <= AZA_BUILD) {
        if (!silent) [self alert:[AZATheme t:@"Estás al día ✅" en:@"Up to date ✅"]
                         message:[NSString stringWithFormat:[AZATheme t:@"Ya tienes la última versión (build %d)."
                                                                     en:@"You have the latest (build %d)."], AZA_BUILD]];
        return;
    }
    // Si dijo "Ahora no" a esta misma versión, no insistir en un rato
    if (silent && latest == gDeclined && -gDeclinedAt.timeIntervalSinceNow < 3 * 3600) return;
    [self azaOffer:latest page:page body:body manifest:manifestURL tries:0];
}

- (void)azaOffer:(int)latest page:(NSString *)page body:(NSString *)body manifest:(NSString *)manifestURL tries:(int)tries {
    UIViewController *host = [self azaTop];
    // A media animación iOS no deja mostrar nada: esperar a que termine
    if (host.transitionCoordinator && tries < 4) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self azaOffer:latest page:page body:body manifest:manifestURL tries:tries + 1];
        });
        return;
    }
    if (!host.viewIfLoaded.window || [host isKindOfClass:[UIAlertController class]]) { gLastCheck = nil; return; }

    BOOL ota = manifestURL.length > 0;
    NSString *tail = ota
        ? [AZATheme t:@"Toca Actualizar: se instala sola, sin firmar nada. 🎉" en:@"Tap Update: it installs by itself, no signing. 🎉"]
        : [AZATheme t:@"Toca Descargar, firma con AZASing e instala." en:@"Tap Download, sign with AZASing and install."];
    NSString *msg = [NSString stringWithFormat:
        [AZATheme t:@"Tu versión: build %d\nNueva: build %d\n\n%@%@" en:@"Your version: build %d\nNew: build %d\n\n%@%@"],
        AZA_BUILD, latest, body.length ? [body stringByAppendingString:@"\n\n"] : @"", tail];
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:[AZATheme t:@"¡Hay una versión nueva! 🎉" en:@"New version available! 🎉"]
                         message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:ota ? [AZATheme t:@"Actualizar" en:@"Update"] : [AZATheme t:@"Descargar" en:@"Download"]
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (ota) [self azaInstallOTA:manifestURL];
        else [self azaOpenURL:page ?: @"https://github.com/Zepeda27/AZAWhats/releases"];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:[AZATheme t:@"Ahora no" en:@"Not now"]
                                          style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
        gDeclined = latest; gDeclinedAt = [NSDate date];
    }]];
    [host presentViewController:a animated:YES completion:nil];
}

// Instalación OTA: iOS muestra "¿Instalar AZAWhats?" y la cambia sola.
// Solo si iOS aceptó el pedido, WhatsApp se despide y se cierra para dejarse reemplazar.
- (void)azaInstallOTA:(NSString *)manifestURL {
    NSString *enc = [manifestURL stringByAddingPercentEncodingWithAllowedCharacters:
                     [NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:
                @"itms-services://?action=download-manifest&url=%@", enc]];
    void (^failed)(void) = ^{
        [self alert:[AZATheme t:@"No se pudo actualizar" en:@"Couldn't update"]
            message:[AZATheme t:@"iOS no abrió el instalador. Intenta de nuevo."
                             en:@"iOS didn't open the installer. Try again."]];
    };
    if (!u) { failed(); return; }
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (success) [self azaCloseForUpdate]; else failed();
        });
    }];
}

// Pantalla de despedida -> animación de cierre de iOS -> fin del proceso.
- (void)azaCloseForUpdate {
    UIWindow *w = self.view.window;
    if (w) {
        UIView *cover = [[UIView alloc] initWithFrame:w.bounds];
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.backgroundColor = [AZATheme background];
        cover.alpha = 0;

        UILabel *logo = [UILabel new];
        logo.text = @"AW";
        logo.font = [UIFont systemFontOfSize:72 weight:UIFontWeightHeavy];
        logo.textColor = [AZATheme gold];

        UILabel *title = [UILabel new];
        title.text = [AZATheme t:@"Actualizando AZAWhats" en:@"Updating AZAWhats"];
        title.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
        title.textColor = [UIColor labelColor];

        UILabel *hint = [UILabel new];
        hint.text = [AZATheme t:@"WhatsApp se va a cerrar. Toca Instalar cuando iOS te lo pida."
                             en:@"WhatsApp will close. Tap Install when iOS asks."];
        hint.font = [UIFont systemFontOfSize:15];
        hint.textColor = [UIColor secondaryLabelColor];
        hint.textAlignment = NSTextAlignmentCenter;
        hint.numberOfLines = 0;

        UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[logo, title, hint]];
        st.axis = UILayoutConstraintAxisVertical;
        st.alignment = UIStackViewAlignmentCenter;
        st.spacing = 10;
        st.translatesAutoresizingMaskIntoConstraints = NO;
        [cover addSubview:st];
        [w addSubview:cover];
        [NSLayoutConstraint activateConstraints:@[
            [st.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor],
            [st.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
            [st.widthAnchor constraintLessThanOrEqualToAnchor:cover.widthAnchor constant:-64],
        ]];

        BOOL calm = UIAccessibilityIsReduceMotionEnabled();
        if (!calm) logo.transform = CGAffineTransformMakeScale(0.6, 0.6);
        [UIView animateWithDuration:0.35 animations:^{ cover.alpha = 1; }];
        [UIView animateWithDuration:0.7 delay:0.1 usingSpringWithDamping:0.6 initialSpringVelocity:0
                            options:0 animations:^{ logo.transform = CGAffineTransformIdentity; } completion:nil];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Volver a la pantalla de inicio con la animación normal de iOS
        UIApplication *app = [UIApplication sharedApplication];
        SEL home = NSSelectorFromString(@"suspend");
        if ([app respondsToSelector:home]) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [app performSelector:home];
            #pragma clang diagnostic pop
        }
        // Un momento para que WhatsApp guarde lo suyo al pasar a segundo plano
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ exit(0); });
    });
}

// Barra "Reiniciar para aplicar": aparece abajo cuando cambias algo que necesita reabrir WhatsApp
- (void)showRestartBar {
    if (_restartBar) {
        [self.view bringSubviewToFront:_restartBar];
        return;
    }
    UIView *host = self.navigationController.view ?: self.view;
    UIControl *bar = [[UIControl alloc] init];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addTarget:self action:@selector(azaRestart) forControlEvents:UIControlEventTouchUpInside];

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    blur.userInteractionEnabled = NO;

    UIView *pill = [[UIView alloc] init];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = [AZATheme accent];
    pill.layer.cornerRadius = 26; pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.userInteractionEnabled = NO;

    UIColor *ink = AZAInkOn([AZATheme accent]);
    UIImageView *ico = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.triangle.2.circlepath" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightBold]]];
    ico.tintColor = ink;
    UILabel *lab = AZAText([AZATheme t:@"Reiniciar para aplicar los cambios" en:@"Restart to apply the changes"], 16, UIFontWeightSemibold, ink);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ico, lab]];
    row.spacing = 9; row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [pill addSubview:row];
    [bar addSubview:blur];
    [bar addSubview:pill];
    [host addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:host.leadingAnchor], [bar.trailingAnchor constraintEqualToAnchor:host.trailingAnchor], [bar.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
        [blur.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor], [blur.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor], [blur.topAnchor constraintEqualToAnchor:bar.topAnchor], [blur.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [pill.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:16], [pill.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-16],
        [pill.topAnchor constraintEqualToAnchor:bar.topAnchor constant:10],
        [pill.bottomAnchor constraintEqualToAnchor:bar.safeAreaLayoutGuide.bottomAnchor constant:-10], [pill.heightAnchor constraintEqualToConstant:52],
        [row.centerXAnchor constraintEqualToAnchor:pill.centerXAnchor], [row.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
    ]];
    _restartBar = bar;
    [host layoutIfNeeded];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        bar.transform = CGAffineTransformMakeTranslation(0, bar.bounds.size.height);
        [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:0 animations:^{ bar.transform = CGAffineTransformIdentity; } completion:nil];
    }
    self.tableView.contentInset = UIEdgeInsetsMake(self.tableView.contentInset.top, 0, 64, 0);
    [[UIImpactFeedbackGenerator new] impactOccurred];
}

// Cierra WhatsApp con una animación limpia para que al reabrir entren los cambios
- (void)azaRestart {
    UIWindow *w = self.view.window;
    if (w) {
        UIView *cover = [[UIView alloc] initWithFrame:w.bounds];
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.backgroundColor = [AZATheme background];
        cover.alpha = 0;
        UILabel *logo = AZAText(@"AW", 72, UIFontWeightHeavy, [AZATheme gold]);
        UILabel *title = AZAText([AZATheme t:@"Reiniciando AZAWhats" en:@"Restarting AZAWhats"], 22, UIFontWeightBold, UIColor.labelColor);
        UILabel *hint = AZAText([AZATheme t:@"WhatsApp se va a cerrar. Ábrelo de nuevo para ver los cambios." en:@"WhatsApp will close. Open it again to see the changes."], 15, UIFontWeightRegular, UIColor.secondaryLabelColor);
        hint.textAlignment = NSTextAlignmentCenter; hint.numberOfLines = 0;
        UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[logo, title, hint]];
        st.axis = UILayoutConstraintAxisVertical; st.alignment = UIStackViewAlignmentCenter; st.spacing = 10;
        st.translatesAutoresizingMaskIntoConstraints = NO;
        [cover addSubview:st];
        [w addSubview:cover];
        [NSLayoutConstraint activateConstraints:@[
            [st.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor], [st.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
            [st.widthAnchor constraintLessThanOrEqualToAnchor:cover.widthAnchor constant:-64],
        ]];
        BOOL calm = UIAccessibilityIsReduceMotionEnabled();
        if (!calm) logo.transform = CGAffineTransformMakeScale(0.6, 0.6);
        [UIView animateWithDuration:0.3 animations:^{ cover.alpha = 1; }];
        [UIView animateWithDuration:0.7 delay:0.1 usingSpringWithDamping:0.6 initialSpringVelocity:0 options:0 animations:^{ logo.transform = CGAffineTransformIdentity; } completion:nil];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        SEL home = NSSelectorFromString(@"suspend");
        if ([app respondsToSelector:home]) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [app performSelector:home];
            #pragma clang diagnostic pop
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
    });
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
    [[self azaTop] presentViewController:a animated:YES completion:nil];
}

@end
