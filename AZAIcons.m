#import "AZAIcons.h"
#import "AZATheme.h"
#import "AZAFonts.h"

// =====================================================================
// AZAWhats — Cambiar el ícono de la app
// Habilita los 14 íconos alternativos que WhatsApp ya trae adentro
// (AppIcon-01 … AppIcon-14) + el original, usando setAlternateIconName:.
// =====================================================================

@implementation AZAIconPickerController {
    NSArray *_items;   // [NSNull] (original) + @"AppIcon-01" … @"AppIcon-14"
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [AZATheme styleTable:self.tableView];
    self.title = [AZATheme t:@"Ícono de la app" en:@"App icon"];
    self.tableView.rowHeight = 70;

    NSMutableArray *a = [NSMutableArray arrayWithObject:[NSNull null]];
    for (int i = 1; i <= 14; i++) [a addObject:[NSString stringWithFormat:@"AppIcon-%02d", i]];
    _items = a;

    // Botón cerrar si venimos presentados modalmente.
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(azaClose)];
    }
}

- (void)azaClose { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; AZAFontsSetMenuOpen(YES); }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; AZAFontsSetMenuOpen(NO); }

// Carga la imagen de vista previa desde el bundle.
- (UIImage *)previewFor:(id)item {
    NSString *file;
    if (item == [NSNull null]) file = @"AppIcon60x60@2x.png";
    else file = [NSString stringWithFormat:@"%@@3x.png", item];
    NSString *path = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:file];
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img && item != [NSNull null]) {
        // respaldo @2x
        path = [[NSBundle mainBundle].bundlePath
                stringByAppendingPathComponent:[NSString stringWithFormat:@"%@@2x.png", item]];
        img = [UIImage imageWithContentsOfFile:path];
    }
    return img;
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _items.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"aza"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"aza"];
    c.backgroundColor = [AZATheme card];

    id item = _items[ip.row];
    if (item == [NSNull null])
        c.textLabel.text = [AZATheme t:@"Original (WhatsApp)" en:@"Original (WhatsApp)"];
    else
        c.textLabel.text = [NSString stringWithFormat:@"%@ %d",
                            [AZATheme t:@"Ícono" en:@"Icon"], (int)ip.row];

    UIImage *img = [self previewFor:item];
    c.imageView.image = img;
    c.imageView.layer.cornerRadius = 10;
    c.imageView.layer.masksToBounds = YES;
    c.imageView.contentMode = UIViewContentModeScaleAspectFit;

    NSString *cur = [UIApplication sharedApplication].alternateIconName;
    BOOL isCurrent = (item == [NSNull null] && cur == nil) ||
                     ([item isKindOfClass:[NSString class]] && [cur isEqualToString:item]);
    c.accessoryType = isCurrent ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

// Mantener el ícono de preview a tamaño fijo.
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)ip {
    CGFloat side = 46;
    c.imageView.bounds = CGRectMake(0, 0, side, side);
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    id item = _items[ip.row];
    NSString *name = (item == [NSNull null]) ? nil : (NSString *)item;

    if (![[UIApplication sharedApplication] supportsAlternateIcons]) {
        [self azaAlert:[AZATheme t:@"No disponible" en:@"Not available"]
                   msg:[AZATheme t:@"Este iPhone no permite cambiar el ícono."
                                 en:@"This device doesn't support changing the icon."]];
        return;
    }

    [[UIApplication sharedApplication] setAlternateIconName:name completionHandler:^(NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err) {
                [self azaAlert:[AZATheme t:@"No se pudo cambiar" en:@"Couldn't change"]
                           msg:err.localizedDescription];
            } else {
                [t reloadData];
            }
        });
    }];
}

- (void)azaAlert:(NSString *)title msg:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
