#import "AZABackup.h"
#import "AZACloud.h"
#import "AZARestore.h"
#import "AZAStorage.h"
#import "AZASettingsController.h"
#import "AZATools.h"
#import "AZACards.h"
#import "AZATheme.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// =====================================================================
// AZAWhats — Respaldo: todo en una sola pantalla
// Estado y próxima copia, dónde se guarda, qué se respalda, cada cuánto,
// restaurar, y lo que se guarda a mano (chats en otra app y ajustes de AZAWhats).
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }
static NSString *AZABytes(unsigned long long b) { return b < 1000 ? @"0 KB" : [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile]; }
static NSString *AZAWhen(NSDate *d, BOOL time) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:[AZATheme.language isEqual:@"en"] ? @"en_US" : @"es"];
    f.dateStyle = NSDateFormatterMediumStyle; f.timeStyle = time ? NSDateFormatterShortStyle : NSDateFormatterNoStyle;
    f.doesRelativeDateFormatting = YES;
    NSString *s = [f stringFromDate:d];
    return s.length ? [[s substringToIndex:1].localizedUppercaseString stringByAppendingString:[s substringFromIndex:1]] : @"";
}

static UIColor *AZAInk(UIColor *back) {           // letra que se lea sobre ese color
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [back getRed:&r green:&g blue:&b alpha:&a];
    return 0.299 * r + 0.587 * g + 0.114 * b > 0.55 ? UIColor.blackColor : UIColor.whiteColor;
}

typedef NS_ENUM(NSInteger, AZASec) { AZASecNow, AZASecWhere, AZASecWhat, AZASecHow, AZASecRestore, AZASecHand, AZASecCount };
enum { kChats = 0xFFB454, kMedia = 0x2D9CFF, kCalls = 0xE23BE8, kGood = 0x3DDC5B, kSoon = 0xFF9F2E };

@interface AZABackupController () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end
@implementation AZABackupController {
    UITableView *_table;
    UIButton *_go;
    unsigned long long _chats, _media, _calls;
    BOOL _measured, _busy, _wasRunning, _wasRestoring;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Respaldo", @"Backup");
    _table = AZACardTable(self, 76);
    _go = AZABigButton(self, @selector(startStop));
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:kAZABackupChanged object:nil];
    [self refresh];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self refresh]; [self measure]; }

- (void)measure {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long chats = 0, media = 0, calls = 0;
        for (NSURL *u in [AZABackup databases]) chats += [[NSFileManager.defaultManager attributesOfItemAtPath:u.path error:nil] fileSize];
        NSDictionary<NSString *, NSURL *> *roots = [AZABackup mediaRoots];
        for (NSString *k in roots) {
            unsigned long long s = AZAFolderSize(roots[k].path);
            if ([k isEqual:@"Llamadas"]) calls += s; else media += s;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_chats = chats; self->_media = media; self->_calls = calls; self->_measured = YES;
            [self refresh];
        });
    });
}
// Mientras sube cambia a cada rato: solo se vuelve a dibujar lo que se mueve
- (void)changed {
    BOOL run = AZABackup.shared.running, rest = AZARestore.busy;
    if (run != _wasRunning || rest != _wasRestoring || !(run || rest)) { [self refresh]; return; }
    [UIView performWithoutAnimation:^{ [self->_table reloadSections:[NSIndexSet indexSetWithIndex:run ? AZASecNow : AZASecRestore] withRowAnimation:UITableViewRowAnimationNone]; }];
}
- (void)refresh {
    _wasRunning = AZABackup.shared.running; _wasRestoring = AZARestore.busy;
    [_table reloadData];
    BOOL on = _wasRunning || ([AZABackup linked] && !_wasRestoring);
    [_go setTitle:_wasRunning ? T(@"Detener", @"Stop") : T(@"Respaldar ahora", @"Back up now") forState:UIControlStateNormal];
    _go.enabled = on;
    _go.backgroundColor = _wasRunning ? UIColor.systemRedColor : on ? [AZATheme accent] : [AZATheme separator];
    [_go setTitleColor:_wasRunning ? UIColor.whiteColor : AZAInk([AZATheme accent]) forState:UIControlStateNormal];
    [_go setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateDisabled];
}
- (void)startStop {
    if (AZABackup.shared.running) [AZABackup.shared stop]; else [AZABackup.shared start:YES];
    [self refresh];
}
- (void)tell:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Tabla

- (NSArray<NSString *> *)restores {
    if (AZARestore.busy) return @[@"stop"];
    return AZARestore.canUndo ? @[@"cloud", @"file", @"media", @"undo"] : @[@"cloud", @"file", @"media"];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return AZASecCount; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    switch ((AZASec)s) {
        case AZASecNow: return 1;
        case AZASecWhere: return 1 + AZABackup.clouds.count;
        case AZASecWhat: return 4;
        case AZASecHow: return 2;
        case AZASecRestore: return 1 + self.restores.count;
        default: return 3;
    }
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }

- (UITableViewCell *)nowCell {
    AZABackup *b = AZABackup.shared;
    id<AZACloud> c = [AZABackup linked];
    UIColor *dim = UIColor.secondaryLabelColor, *accent = [AZATheme accent];
    unsigned long long total = _chats + (b.media ? _media : 0) + (b.calls ? _calls : 0);
    UILabel *size = AZAText(_measured ? AZABytes(total) : @"…", 26, UIFontWeightHeavy, UIColor.labelColor);
    AZAKeep(size);
    UIStackView *top = AZAStack(UILayoutConstraintAxisHorizontal, 10, @[AZAStack(UILayoutConstraintAxisVertical, 2, @[
        AZAText(T(@"Tu copia", @"Your copy"), 17, UIFontWeightBold, UIColor.labelColor),
        AZAText(!c ? T(@"Vincula una nube para empezar.", @"Link a cloud to start.") : b.last ? [T(@"Última: ", @"Last: ") stringByAppendingString:AZAWhen(b.last, YES)] : T(@"Todavía no hay copias.", @"No copies yet."),
                13, UIFontWeightRegular, dim)]), size]);
    AZABar *bar = [AZABar new];
    bar.backgroundColor = [AZATheme separator];
    if (b.running) { bar.full = 1; bar.parts = @[@[@(b.progress), accent]]; }
    else {
        bar.full = MAX(1.0, (double)total);
        NSMutableArray *seg = [NSMutableArray array];
        for (NSArray *p in @[@[@(_chats), AZAHex(kChats)], @[@(b.media ? _media : 0), AZAHex(kMedia)], @[@(b.calls ? _calls : 0), AZAHex(kCalls)]])
            if ([p[0] unsignedLongLongValue] * 500 > total) [seg addObject:p];
        bar.parts = seg;
    }
    NSString *label, *value;
    UIColor *color = accent;
    if (b.running) { label = T(@"Respaldando", @"Backing up"); value = b.status ?: @"…"; }
    else if (b.status) { label = T(@"Respaldo sin terminar", @"Backup not finished"); value = b.status; color = AZAHex(kSoon); }
    else {
        label = T(@"Próxima copia", @"Next copy");
        value = !b.every ? T(@"Cuando tú quieras", @"Whenever you want") : !c ? T(@"Falta vincular una nube", @"Link a cloud first")
              : b.due.timeIntervalSinceNow > 0 ? AZAWhen(b.due, NO) : T(@"Al abrir WhatsApp", @"When WhatsApp opens");
    }
    BOOL longText = value.length > 24;
    UIStackView *all = AZAStack(UILayoutConstraintAxisVertical, 4, @[top, bar, AZAText(label, 13, UIFontWeightRegular, dim),
        AZAText(value, longText ? 15 : 21, longText ? UIFontWeightSemibold : UIFontWeightHeavy, color)]);
    [all setCustomSpacing:14 afterView:top]; [all setCustomSpacing:12 afterView:bar];
    return AZACard(all, 16);
}
- (UITableViewCell *)cloudCell:(id<AZACloud>)x {
    BOOL linked = x.available && x.account;
    UIView *badge = linked ? AZABadge(T(@"Vinculada", @"Linked"), AZAHex(kGood)) : x.available ? nil : AZABadge(T(@"Próximamente", @"Coming soon"), AZAHex(kSoon));
    UITableViewCell *c = AZACardRow(@"externaldrive.badge.icloud", linked ? AZAHex(kGood) : UIColor.secondaryLabelColor, x.name, x.available ? UIColor.labelColor : UIColor.secondaryLabelColor, badge,
        linked ? x.account : x.available ? T(@"Toca para vincular", @"Tap to link") : T(@"Falta conectarla en AZAWhats", @"Not connected in AZAWhats yet"), x.available ? @[AZAArrow()] : nil);
    if (x.available) c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (UITableViewCell *)whatCell:(NSInteger)i {
    AZABackup *b = AZABackup.shared;
    BOOL on = i == 0 || (i == 1 ? b.media : b.calls);
    UIImageView *check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:on ? @"checkmark.circle.fill" : @"circle" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightRegular]]];
    check.tintColor = i == 0 ? UIColor.secondaryLabelColor : on ? [AZATheme accent] : UIColor.tertiaryLabelColor;
    AZAKeep(check);
    UILabel *size = AZAText(_measured ? AZABytes(i == 0 ? _chats : i == 1 ? _media : _calls) : @"…", 15, UIFontWeightBold, UIColor.labelColor);
    AZAKeep(size);
    UITableViewCell *c = AZACardRow(@[@"message", @"photo.on.rectangle", @"recordingtape"][i], AZAHex((uint32_t[]){ kChats, kMedia, kCalls }[i]),
        @[T(@"Chats", @"Chats"), T(@"Fotos, videos y audios", @"Photos, videos and audio"), T(@"Llamadas grabadas", @"Recorded calls")][i], UIColor.labelColor,
        i == 0 ? AZABadge(T(@"Siempre", @"Always"), AZAHex(kGood)) : nil,
        i == 0 ? T(@"Todo lo que WhatsApp necesita para recuperarlos", @"Everything WhatsApp needs to recover them") : nil, @[size, check]);
    if (i) c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (UITableViewCell *)restoreCell:(NSString *)k {
    BOOL linked = [AZABackup linked] != nil, free = !AZABackup.shared.running;
    NSString *icon, *title, *info = nil; BOOL on = free;
    if ([k isEqual:@"stop"])       { icon = @"stop.circle"; title = T(@"Detener", @"Stop"); on = YES; }
    else if ([k isEqual:@"cloud"]) { icon = @"icloud.and.arrow.down"; title = T(@"Desde la nube", @"From the cloud"); info = T(@"Eliges cuál de tus copias", @"You choose which copy"); on = free && linked; }
    else if ([k isEqual:@"file"])  { icon = @"folder"; title = T(@"Desde un archivo", @"From a file"); info = T(@"Un .zip del iPhone, MEGA, Dropbox…", @"A .zip from the iPhone, MEGA, Dropbox…"); }
    else if ([k isEqual:@"media"]) { icon = @"photo.on.rectangle"; title = T(@"Fotos, videos y llamadas", @"Photos, videos and calls"); info = T(@"Los baja de la nube a su lugar", @"Downloads them back into place"); on = free && linked; }
    else                           { icon = @"arrow.uturn.backward"; title = T(@"Deshacer la restauración", @"Undo the restore"); info = T(@"Vuelve a los chats de antes", @"Back to your previous chats"); }
    BOOL red = [k isEqual:@"stop"];
    UITableViewCell *c = AZACardRow(icon, red ? UIColor.systemRedColor : on ? [AZATheme accent] : UIColor.tertiaryLabelColor, title,
        red ? UIColor.systemRedColor : on ? UIColor.labelColor : UIColor.secondaryLabelColor, nil, info, red ? nil : @[AZAArrow()]);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    AZABackup *b = AZABackup.shared;
    __weak AZABackupController *me = self;
    NSInteger r = ip.row;
    switch ((AZASec)ip.section) {
        case AZASecNow: return [self nowCell];
        case AZASecWhere:
            return r ? [self cloudCell:AZABackup.clouds[r - 1]] : AZACardTitle(T(@"Dónde se guarda", @"Where it's saved"), T(@"En tu propia cuenta. Se conservan las 3 últimas copias.", @"In your own account. The last 3 copies are kept."));
        case AZASecWhat:
            return r ? [self whatCell:r - 1] : AZACardTitle(T(@"Qué se respalda", @"What's backed up"), T(@"De las fotos, videos y llamadas solo se sube lo nuevo.", @"For photos, videos and calls only new files are uploaded."));
        case AZASecHow:
            if (r) return AZACardMenu(@"wifi", T(@"Subir con", @"Upload over"), T(@"Para no gastar tus datos", @"To save your data plan"),
                @[@[@1, T(@"Solo Wi-Fi", @"Wi-Fi only")], @[@0, T(@"Wi-Fi y datos", @"Wi-Fi and data")]], b.wifiOnly, ^(NSInteger v) { b.wifiOnly = v; [me refresh]; });
            return AZACardMenu(@"clock.arrow.circlepath", T(@"Copia automática", @"Automatic copy"), T(@"Se hace al abrir WhatsApp, cuando ya toca", @"Runs when WhatsApp opens and it's due"),
                @[@[@0, T(@"Nunca", @"Never")], @[@1, T(@"Diaria", @"Daily")], @[@7, T(@"Semanal", @"Weekly")], @[@30, T(@"Mensual", @"Monthly")]], b.every, ^(NSInteger v) {
                    b.every = v; [me refresh];
                    if (v && ![AZABackup linked]) [me tell:T(@"Para que se haga sola, vincula primero una nube.", @"Link a cloud first so it can run by itself.")];
                });
        case AZASecRestore:
            return r ? [self restoreCell:self.restores[r - 1]] : AZACardTitle(T(@"Restaurar", @"Restore"), AZARestore.status ?:
                T(@"Cambia los chats de este iPhone por los de la copia. Lo de ahora se guarda por si quieres deshacerlo.", @"Replaces the chats on this iPhone with the copy. What you have now is kept in case you want to undo it."));
        default: {
            UITableViewCell *c = AZACardRow(@[@"square.and.arrow.up", @"arrow.up.doc", @"arrow.down.doc"][r], [AZATheme accent],
                @[_busy ? T(@"Preparando…", @"Preparing…") : T(@"Guardar los chats en otra app", @"Save chats to another app"), T(@"Exportar ajustes de AZAWhats", @"Export AZAWhats settings"), T(@"Importar ajustes de AZAWhats", @"Import AZAWhats settings")][r],
                UIColor.labelColor, nil, @[T(@"MEGA, Dropbox, Archivos…", @"MEGA, Dropbox, Files…"), T(@"Interruptores, colores, letra y barra", @"Switches, colors, font and bar"), T(@"De un archivo que exportaste antes", @"From a file you exported before")][r], @[AZAArrow()]);
            c.selectionStyle = UITableViewCellSelectionStyleDefault;
            return c;
        }
    }
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    AZABackup *b = AZABackup.shared;
    NSInteger r = ip.row;
    if (ip.section == AZASecWhere && r) [self cloud:AZABackup.clouds[r - 1]];
    else if (ip.section == AZASecWhat && r > 1) { if (r == 2) b.media = !b.media; else b.calls = !b.calls; [self refresh]; }
    else if (ip.section == AZASecRestore && r) [self restore:self.restores[r - 1]];
    else if (ip.section == AZASecHand) { if (r == 0) [self saveChats:[t rectForRowAtIndexPath:ip]]; else if (r == 1) [self exportSettings:[t rectForRowAtIndexPath:ip]]; else [self importSettings]; }
}

#pragma mark Acciones

- (void)cloud:(id<AZACloud>)x {
    if (!x.available) return;
    if (!x.account) {
        [x linkFrom:self done:^(NSString *e) {
            if (!e) for (id<AZACloud> o in AZABackup.clouds) if (o != x && o.account) [o unlink];    // una nube a la vez
            [self refresh];
            if (e.length) [self tell:e];
        }];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:x.account
        message:T(@"Los respaldos que ya subiste no se borran.", @"Backups already uploaded are not deleted.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Desvincular", @"Unlink") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *y) { [AZABackup.shared stop]; [x unlink]; [self refresh]; }]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)restore:(NSString *)k {
    if ([k isEqual:@"stop"]) { [AZARestore stop]; return; }
    if (AZARestore.busy) return;
    if (AZABackup.shared.running) { [self tell:T(@"Espera a que termine el respaldo o detenlo.", @"Wait for the backup to finish or stop it.")]; return; }
    if (([k isEqual:@"cloud"] || [k isEqual:@"media"]) && ![AZABackup linked]) { [self tell:T(@"Vincula primero una nube.", @"Link a cloud first.")]; return; }
    if ([k isEqual:@"cloud"]) [AZARestore fromCloud:self]; else if ([k isEqual:@"file"]) [AZARestore fromFile:self];
    else if ([k isEqual:@"media"]) [AZARestore mediaFromCloud:self]; else [AZARestore undo:self];
}
- (void)share:(NSURL *)u from:(CGRect)at then:(void (^)(void))done {
    UIActivityViewController *v = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
    v.popoverPresentationController.sourceView = _table; v.popoverPresentationController.sourceRect = at;
    v.completionWithItemsHandler = ^(UIActivityType y, BOOL ok, NSArray *r, NSError *e) { if (done) done(); };
    [self presentViewController:v animated:YES completion:nil];
}
- (void)saveChats:(CGRect)at {
    if (_busy) return;
    _busy = YES; [self refresh];
    [AZABackup.shared exportChats:^(NSURL *z, NSString *e) {
        self->_busy = NO; [self refresh];
        if (!z) { [self tell:e]; return; }
        [self share:z from:at then:^{ [NSFileManager.defaultManager removeItemAtURL:z error:nil]; }];
    }];
}
- (void)exportSettings:(CGRect)at {
    NSURL *u = [AZASettingsBackup writeFileWithToggles:[AZASettingsController toggleKeys]];
    if (u) [self share:u from:at then:nil]; else [self tell:T(@"No se pudo exportar.", @"Couldn't export.")];
}
- (void)importSettings {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeJSON] asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.firstObject) return;
    NSInteger n = [AZASettingsBackup applyFile:urls.firstObject toggles:[AZASettingsController toggleKeys]];
    [self refresh];
    NSString *m = n < 0 ? T(@"Ese archivo no es de AZAWhats. Elige uno que hayas exportado desde aquí.", @"That file isn't from AZAWhats. Pick one you exported from here.")
                : n == 0 ? T(@"Ya tenías los mismos ajustes.", @"You already had the same settings.")
                : T(@"Ajustes importados. Cierra y abre WhatsApp para que se aplique todo.", @"Settings imported. Close and reopen WhatsApp to apply everything.");
    // el selector de archivos todavía se está cerrando
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self tell:m]; });
}
@end
