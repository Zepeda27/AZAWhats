#import "AZAFakeContacts.h"
#import <objc/runtime.h>
#import "AZATheme.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — Contacto falso (aza_fake_names)
// Le pones a un contacto un nombre que SOLO ves tú (ej. "Mami" → "Juan Querendón").
// Enganchamos los nombres de WAContact (compositeName / shortName / loadedFullName) e
// igualamos por el nombre real: si coincide, devolvemos el falso. Es solo visual en tu
// teléfono — WhatsApp manda los mensajes por el número, no por el nombre, así que la otra
// persona no se entera. (La foto falsa llega en el siguiente.)
// =====================================================================

static NSUserDefaults *FD(void) { return NSUserDefaults.standardUserDefaults; }
static NSString *const kFake = @"aza_fake_names";
static NSString *FT(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

static NSDictionary *FakeMap(void) { return [FD() dictionaryForKey:kFake] ?: @{}; }
static void SaveFakeMap(NSDictionary *m) { [FD() setObject:m forKey:kFake]; }

static NSString *ApplyFake(NSString *orig) {
    if (!orig.length) return orig;
    NSString *fake = FakeMap()[orig];
    return fake.length ? fake : orig;
}

// Un gancho por cada getter de nombre: llama al original e iguala por el nombre real.
#define NAMEHOOK(VAR) \
    static NSString *(*VAR)(id, SEL); \
    static NSString *n_##VAR(id self, SEL _cmd) { return ApplyFake(VAR(self, _cmd)); }
NAMEHOOK(oComposite)
NAMEHOOK(oShort)
NAMEHOOK(oFull)

static void HookName(const char *sel, void *to, void **old) {
    Class c = objc_getClass("WAContact");
    SEL s = sel_registerName(sel);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m || strcmp(method_getTypeEncoding(m) ?: "", "@16@0:8")) return;
    *old = (void *)method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)to, "@16@0:8")) method_setImplementation(m, (IMP)to);
}

__attribute__((constructor)) static void AZAFakeLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    HookName("compositeName", (void *)n_oComposite, (void **)&oComposite);
    HookName("shortName", (void *)n_oShort, (void **)&oShort);
    HookName("loadedFullName", (void *)n_oFull, (void **)&oFull);
    AZALog(@"🎭 contacto falso: ganchos puestos (%lu alias)", (unsigned long)FakeMap().count);
}

#pragma mark - Pantalla

@implementation AZAFakeContactsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = FT(@"Contacto falso", @"Fake contact");
    [AZATheme styleTable:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSArray *)keys { return [FakeMap().allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return FT(@"Escribe el nombre real tal como lo tienes guardado y el nombre falso. Solo lo ves tú en tu teléfono; la otra persona no se entera. (La foto llega pronto.)",
              @"Type the real name as you have it saved, and the fake name. Only you see it on your phone. (Photo coming soon.)");
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return MAX(1, (NSInteger)[self keys].count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *k = [self keys];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card]; c.textLabel.textColor = UIColor.labelColor; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (k.count == 0) {
        c.textLabel.text = FT(@"Sin contactos falsos", @"No fake contacts");
        c.detailTextLabel.text = FT(@"Toca + para agregar uno", @"Tap + to add one");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSString *real = k[ip.row];
    c.textLabel.text = FakeMap()[real];
    c.detailTextLabel.text = [FT(@"Real: ", @"Real: ") stringByAppendingString:real];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *k = [self keys];
    if (k.count == 0) { [self add]; return; }
    [self editReal:k[ip.row]];
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return [self keys].count > 0; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    NSArray *k = [self keys]; if (ip.row >= (NSInteger)k.count) return;
    NSMutableDictionary *m = [FakeMap() mutableCopy];
    [m removeObjectForKey:k[ip.row]];
    SaveFakeMap(m); [self.tableView reloadData];
}
- (void)add { [self editReal:nil]; }
- (void)editReal:(NSString *)real {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:FT(@"Contacto falso", @"Fake contact")
                                                              message:FT(@"Nombre real (como lo tienes guardado) y nombre falso.", @"Real name (as saved) and fake name.")
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = FT(@"Nombre real", @"Real name"); tf.text = real; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = FT(@"Nombre falso", @"Fake name"); tf.text = real ? FakeMap()[real] : @""; }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Guardar", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *r = [(wa.textFields[0].text ?: @"") stringByTrimmingCharactersInSet:ws];
        NSString *f = [(wa.textFields[1].text ?: @"") stringByTrimmingCharactersInSet:ws];
        NSMutableDictionary *m = [FakeMap() mutableCopy];
        if (real && ![real isEqualToString:r]) [m removeObjectForKey:real];   // cambió el nombre real
        if (r.length && f.length) m[r] = f;
        SaveFakeMap(m); [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:FT(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
