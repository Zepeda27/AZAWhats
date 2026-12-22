#import "AZAFonts.h"
#import "AZATheme.h"

// =====================================================================
// AZAWhats — Fuentes + Tamaño de letra
//  - Reemplaza la fuente del sistema de WhatsApp (hook a UIFont) por una
//    familia elegida (de las que iOS ya trae), y escala el tamaño.
//  - Llaves: aza_font_family (familia o "system") y aza_font_scale (double).
//  - Aplica a texto nuevo; para verlo completo conviene reabrir WhatsApp.
// =====================================================================

// ---- cache (para no leer NSUserDefaults en cada creación de fuente) ----
static double gScale = 1.0;
static NSString *gFamily = nil;   // nil = sistema

static void AZAFontsReload(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    id s = [d objectForKey:@"aza_font_scale"];
    gScale = s ? [d doubleForKey:@"aza_font_scale"] : 1.0;
    if (gScale <= 0.3 || gScale > 3.0) gScale = 1.0;
    NSString *f = [d stringForKey:@"aza_font_family"];
    gFamily = (f.length && ![f isEqualToString:@"system"]) ? [f copy] : nil;
}

static int gMenuDepth = 0;   // >0 = menú AZA abierto → no tocar fuentes
void AZAFontsSetMenuOpen(BOOL open) { if (open) gMenuDepth++; else if (gMenuDepth > 0) gMenuDepth--; }

static BOOL AZAFontsActive(void) { return gMenuDepth == 0 && ((gFamily != nil) || (gScale != 1.0)); }

// Construye la fuente personalizada (no llama a systemFont → sin recursión).
static UIFont *AZAMakeFont(NSString *family, CGFloat size, BOOL bold) {
    UIFontDescriptor *desc =
        [UIFontDescriptor fontDescriptorWithFontAttributes:@{ UIFontDescriptorFamilyAttribute: family }];
    if (bold) {
        UIFontDescriptor *b = [desc fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
        if (b) desc = b;
    }
    return [UIFont fontWithDescriptor:desc size:size];
}

// Lista curada de fuentes bonitas que iOS ya trae.
NSArray<NSString *> *AZAFontFamilies(void) {
    return @[ @"Avenir Next", @"Georgia", @"Palatino", @"Didot", @"Baskerville",
              @"American Typewriter", @"Menlo", @"Chalkboard SE", @"Noteworthy",
              @"Marker Felt", @"Bradley Hand", @"Snell Roundhand" ];
}

%hook UIFont

+ (UIFont *)systemFontOfSize:(CGFloat)size {
    if (!AZAFontsActive()) return %orig;
    CGFloat sz = size * gScale;
    if (gFamily) { UIFont *f = AZAMakeFont(gFamily, sz, NO); if (f) return f; }
    return %orig(sz);
}

+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    if (!AZAFontsActive()) return %orig;
    CGFloat sz = size * gScale;
    BOOL bold = (weight >= UIFontWeightSemibold);
    if (gFamily) { UIFont *f = AZAMakeFont(gFamily, sz, bold); if (f) return f; }
    return %orig(sz, weight);
}

+ (UIFont *)boldSystemFontOfSize:(CGFloat)size {
    if (!AZAFontsActive()) return %orig;
    CGFloat sz = size * gScale;
    if (gFamily) { UIFont *f = AZAMakeFont(gFamily, sz, YES); if (f) return f; }
    return %orig(sz);
}

+ (UIFont *)italicSystemFontOfSize:(CGFloat)size {
    if (!AZAFontsActive()) return %orig;
    CGFloat sz = size * gScale;
    if (gFamily) { UIFont *f = AZAMakeFont(gFamily, sz, NO); if (f) return f; }
    return %orig(sz);
}

// Dynamic Type: lo usa la LISTA de chats y el TEXTO de los mensajes.
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style {
    UIFont *o = %orig;
    if (!AZAFontsActive() || !o) return o;
    CGFloat sz = o.pointSize * gScale;
    if (gFamily) {
        BOOL bold = (o.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold) != 0;
        UIFont *f = AZAMakeFont(gFamily, sz, bold);
        if (f) return f;
    }
    return [o fontWithSize:sz];
}

+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style compatibleWithTraitCollection:(UITraitCollection *)tc {
    UIFont *o = %orig;
    if (!AZAFontsActive() || !o) return o;
    CGFloat sz = o.pointSize * gScale;
    if (gFamily) {
        BOOL bold = (o.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold) != 0;
        UIFont *f = AZAMakeFont(gFamily, sz, bold);
        if (f) return f;
    }
    return [o fontWithSize:sz];
}

// Dígitos monoespaciados (horas): solo escalar, sin cambiar familia.
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    if (!AZAFontsActive()) return %orig;
    return %orig(size * gScale, weight);
}

+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    if (!AZAFontsActive()) return %orig;
    return %orig(size * gScale, weight);
}

%end

%ctor {
    AZAFontsReload();
    [[NSNotificationCenter defaultCenter]
        addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
        usingBlock:^(NSNotification *n) { AZAFontsReload(); }];
}

// =====================================================================
// Selector de FUENTE
// =====================================================================
@implementation AZAFontPickerController {
    NSArray<NSString *> *_fams;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [AZATheme styleTable:self.tableView];
    self.title = [AZATheme t:@"Fuentes" en:@"Fonts"];
    self.tableView.rowHeight = 60;
    NSMutableArray *a = [NSMutableArray arrayWithObject:@"system"];
    [a addObjectsFromArray:AZAFontFamilies()];
    _fams = a;
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(azaClose)];
}
- (void)azaClose { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; AZAFontsSetMenuOpen(YES); }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; AZAFontsSetMenuOpen(NO); }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _fams.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"f"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"f"];
    c.backgroundColor = [AZATheme card];
    NSString *fam = _fams[ip.row];
    if ([fam isEqualToString:@"system"]) {
        c.textLabel.text = [AZATheme t:@"Original (Sistema)" en:@"Original (System)"];
        c.textLabel.font = [UIFont systemFontOfSize:18];
    } else {
        c.textLabel.text = fam;   // el nombre, mostrado EN esa fuente
        UIFont *preview = AZAMakeFont(fam, 20, NO);
        c.textLabel.font = preview ?: [UIFont systemFontOfSize:18];
    }
    NSString *cur = gFamily ?: @"system";
    c.accessoryType = [cur isEqualToString:fam] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSString *fam = _fams[ip.row];
    [[NSUserDefaults standardUserDefaults] setObject:fam forKey:@"aza_font_family"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    AZAFontsReload();
    [t reloadData];
}
@end

// =====================================================================
// Selector de TAMAÑO de letra
// =====================================================================
@implementation AZATextSizeController {
    NSArray<NSNumber *> *_scales;
    NSArray<NSString *> *_labels;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [AZATheme styleTable:self.tableView];
    self.title = [AZATheme t:@"Tamaño de letra" en:@"Text size"];
    self.tableView.rowHeight = 54;
    _scales = @[ @0.85, @0.92, @1.0, @1.1, @1.2, @1.35 ];
    _labels = @[ [AZATheme t:@"Pequeño" en:@"Small"],
                 [AZATheme t:@"Compacto" en:@"Compact"],
                 [AZATheme t:@"Normal" en:@"Normal"],
                 [AZATheme t:@"Grande" en:@"Large"],
                 [AZATheme t:@"Más grande" en:@"Larger"],
                 [AZATheme t:@"Enorme" en:@"Huge"] ];
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(azaClose)];
}
- (void)azaClose { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; AZAFontsSetMenuOpen(YES); }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; AZAFontsSetMenuOpen(NO); }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _scales.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"s"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"s"];
    c.backgroundColor = [AZATheme card];
    double sc = _scales[ip.row].doubleValue;
    c.textLabel.text = _labels[ip.row];
    c.textLabel.font = [UIFont systemFontOfSize:15 * sc];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%d%%", (int)round(sc * 100)];
    c.accessoryType = (fabs(gScale - sc) < 0.01) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    double sc = _scales[ip.row].doubleValue;
    [[NSUserDefaults standardUserDefaults] setDouble:sc forKey:@"aza_font_scale"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    AZAFontsReload();
    [t reloadData];
}
@end
