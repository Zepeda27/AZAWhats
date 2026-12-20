#import "AZAColors.h"
#import "AZATheme.h"

// =====================================================================
// AZAWhats — Temas y colores (color de acento / tinte)
// Cambia el tintColor global de WhatsApp: íconos, botones, enlaces y
// selecciones. (No cambia los globos verdes de los mensajes.)
// Llave: aza_accent_hex ("" = original).
// =====================================================================

static UIColor *AZAColorFromHex(NSString *hex) {
    if (hex.length < 6) return nil;
    unsigned int v = 0;
    [[NSScanner scannerWithString:hex] scanHexInt:&v];
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1.0];
}

static UIColor *AZAAccent(void) {
    NSString *hex = [[NSUserDefaults standardUserDefaults] stringForKey:@"aza_accent_hex"];
    return hex.length ? AZAColorFromHex(hex) : nil;
}

static void AZAApplyAccentToAllWindows(void) {
    UIColor *c = AZAAccent();
    if (!c) return;
    for (UIWindow *w in [UIApplication sharedApplication].windows) w.tintColor = c;
}

%hook UIWindow
- (void)becomeKeyWindow { %orig; UIColor *c = AZAAccent(); if (c) self.tintColor = c; }
- (void)makeKeyAndVisible { %orig; UIColor *c = AZAAccent(); if (c) self.tintColor = c; }
%end

%ctor {
    dispatch_async(dispatch_get_main_queue(), ^{ AZAApplyAccentToAllWindows(); });
}

// ---- lista de colores: {nombre, hex} ----
static NSArray *AZAColorList(void) {
    return @[ @[ @"Verde WhatsApp", @"25D366" ],
              @[ @"Dorado AZA",     @"C8A032" ],
              @[ @"Azul",           @"0A84FF" ],
              @[ @"Turquesa",       @"30B0C7" ],
              @[ @"Índigo",         @"5E5CE6" ],
              @[ @"Morado",         @"AF52DE" ],
              @[ @"Rosa",           @"FF2D55" ],
              @[ @"Rojo",           @"FF3B30" ],
              @[ @"Naranja",        @"FF9500" ],
              @[ @"Amarillo",       @"FFCC00" ],
              @[ @"Menta",          @"00C7A3" ],
              @[ @"Grafito",        @"8E8E93" ] ];
}

static UIImage *AZASwatch(UIColor *c) {
    CGSize sz = CGSizeMake(34, 34);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
    [c setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 34, 34) cornerRadius:8] fill];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@implementation AZAColorsController {
    NSArray *_colors;   // [NSNull](original) + [nombre,hex]...
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [AZATheme t:@"Temas y colores" en:@"Themes & colors"];
    self.tableView.rowHeight = 56;
    NSMutableArray *a = [NSMutableArray arrayWithObject:[NSNull null]];
    [a addObjectsFromArray:AZAColorList()];
    _colors = a;
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(azaClose)];
}
- (void)azaClose { [self dismissViewControllerAnimated:YES completion:nil]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _colors.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
    id item = _colors[ip.row];
    NSString *curHex = [[NSUserDefaults standardUserDefaults] stringForKey:@"aza_accent_hex"] ?: @"";
    if (item == [NSNull null]) {
        c.textLabel.text = [AZATheme t:@"Original (sin cambio)" en:@"Original (no change)"];
        c.imageView.image = AZASwatch([UIColor colorWithWhite:0.4 alpha:0.3]);
        c.accessoryType = curHex.length == 0 ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    } else {
        NSArray *pair = item;
        c.textLabel.text = pair[0];
        c.imageView.image = AZASwatch(AZAColorFromHex(pair[1]));
        c.accessoryType = [curHex isEqualToString:pair[1]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    c.imageView.layer.cornerRadius = 8;
    c.imageView.layer.masksToBounds = YES;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    id item = _colors[ip.row];
    NSString *hex = (item == [NSNull null]) ? @"" : ((NSArray *)item)[1];
    [[NSUserDefaults standardUserDefaults] setObject:hex forKey:@"aza_accent_hex"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    // aplicar al instante
    UIColor *c = hex.length ? AZAColorFromHex(hex) : nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows)
        w.tintColor = c;   // nil = vuelve al tinte por defecto del sistema
    [t reloadData];
}

@end
