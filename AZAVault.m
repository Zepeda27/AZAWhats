#import "AZAVault.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <QuickLook/QuickLook.h>

static NSString *const kStatusFolder = @"Estados";
static NSString *const kVaultChanged = @"AZAVaultChanged";
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

static BOOL AZAIsVideo(NSString *path) {
    return [@[@"mp4", @"mov", @"m4v"] containsObject:path.pathExtension.lowercaseString];
}

@implementation AZAVault
+ (NSString *)folder:(NSString *)name {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [[base stringByAppendingPathComponent:@"AZAWhats"] stringByAppendingPathComponent:name];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
// Nombre fijo por contenido: el mismo estado visto dos veces no se guarda dos veces
static uint64_t AZAHash(const void *p, size_t n, uint64_t h) {
    const uint8_t *b = p;
    for (size_t i = 0; i < n; i++) { h ^= b[i]; h *= 1099511628211ULL; }
    return h;
}
+ (NSString *)place:(uint64_t)hash ext:(NSString *)ext {
    return [[self folder:kStatusFolder] stringByAppendingPathComponent:[NSString stringWithFormat:@"estado_%016llx.%@", hash, ext]];
}
+ (void)stamp:(NSString *)path {                         // fecha de cuando se guardó, no la del original
    [NSFileManager.defaultManager setAttributes:@{ NSFileModificationDate: NSDate.date } ofItemAtPath:path error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:kVaultChanged object:nil]; });
}
+ (NSString *)keepStatusFile:(NSString *)path {
    NSFileManager *fm = NSFileManager.defaultManager;
    unsigned long long size = [[fm attributesOfItemAtPath:path error:nil] fileSize];
    NSFileHandle *h = size ? [NSFileHandle fileHandleForReadingAtPath:path] : nil;
    if (!h) return nil;
    NSData *head = nil;
    @try { head = [h readDataOfLength:65536]; [h closeFile]; } @catch (__unused NSException *e) {}
    if (!head.length) return nil;
    NSString *to = [self place:AZAHash(&size, sizeof size, AZAHash(head.bytes, head.length, 14695981039346656037ULL))
                           ext:path.pathExtension.lowercaseString];
    if ([fm fileExistsAtPath:to]) return to;
    NSError *e = nil;
    if (![fm copyItemAtPath:path toPath:to error:&e]) { AZALog(@"💾 estado: no se pudo guardar (%@)", e.localizedDescription); return nil; }
    [self stamp:to];
    return to;
}
+ (NSString *)keepStatusImage:(UIImage *)image {
    NSData *d = image ? UIImageJPEGRepresentation(image, 0.95) : nil;
    if (!d.length) return nil;
    NSString *to = [self place:AZAHash(d.bytes, MIN(d.length, (NSUInteger)65536), 14695981039346656037ULL) ext:@"jpg"];
    if ([NSFileManager.defaultManager fileExistsAtPath:to]) return to;
    if (![d writeToFile:to atomically:YES]) return nil;
    [self stamp:to];
    return to;
}
@end

#pragma mark - Galería

@interface AZAVaultItem : NSObject <QLPreviewItem>
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSDate *date;
@end
@implementation AZAVaultItem
- (NSURL *)previewItemURL { return [NSURL fileURLWithPath:self.path]; }
- (NSString *)previewItemTitle {
    return [NSDateFormatter localizedStringFromDate:self.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
}
@end

@interface AZAVaultCell : UICollectionViewCell
@property (nonatomic, copy) NSString *path;
@property (nonatomic, readonly) UIImageView *photo;
@property (nonatomic, readonly) UIImageView *play, *check;
@property (nonatomic, readonly) UILabel *when;           // solo donde la fecha importa
@end
@implementation AZAVaultCell
- (instancetype)initWithFrame:(CGRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    self.contentView.backgroundColor = [AZATheme card];
    self.contentView.layer.cornerRadius = 14;
    self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    self.contentView.clipsToBounds = YES;
    _photo = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
    _photo.contentMode = UIViewContentModeScaleAspectFill;
    _photo.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.contentView addSubview:_photo];
    _play = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.circle.fill"]];
    _check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill"]];
    for (UIImageView *v in @[_play, _check]) {
        v.tintColor = UIColor.whiteColor;
        v.layer.shadowOpacity = 0.5; v.layer.shadowRadius = 3; v.layer.shadowOffset = CGSizeZero;
        v.hidden = YES;
        [self.contentView addSubview:v];
    }
    _when = [UILabel new];
    _when.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    _when.textColor = UIColor.whiteColor; _when.textAlignment = NSTextAlignmentCenter; _when.numberOfLines = 2;
    _when.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    _when.hidden = YES;
    [self.contentView addSubview:_when];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.contentView.bounds.size;
    _when.frame = CGRectMake(0, s.height - 34, s.width, 34);
    _play.frame = CGRectMake(8, s.height - 34, 26, 26);
    _check.frame = CGRectMake(s.width - 34, 8, 26, 26);
}
- (void)setSelected:(BOOL)on {
    [super setSelected:on];
    _check.hidden = !on;
    _check.tintColor = [AZATheme accent];
    _photo.alpha = on ? 0.55 : 1;
}
- (void)prepareForReuse { [super prepareForReuse]; _photo.image = nil; self.path = nil; }
@end

@interface AZAStatusVaultController () <QLPreviewControllerDataSource, UICollectionViewDelegateFlowLayout>
@end
@implementation AZAStatusVaultController {
    NSArray<AZAVaultItem *> *_items;
    NSCache *_thumbs;
    dispatch_queue_t _work;
    UILabel *_empty;
    NSString *_folder, *_heading, *_none;
}
+ (instancetype)folder:(NSString *)folder title:(NSString *)title none:(NSString *)none {
    AZAStatusVaultController *c = [self new];
    c->_folder = [folder copy]; c->_heading = [title copy]; c->_none = [none copy];
    return c;
}
- (instancetype)init {
    UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
    l.minimumInteritemSpacing = l.minimumLineSpacing = 8;
    l.sectionInset = UIEdgeInsetsMake(12, 16, 24, 16);
    return [super initWithCollectionViewLayout:l];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _heading ?: T(@"Estados guardados", @"Saved status");
    _thumbs = [NSCache new];
    _work = dispatch_queue_create("aza.vault", DISPATCH_QUEUE_SERIAL);
    self.collectionView.backgroundColor = [AZATheme background];
    self.collectionView.alwaysBounceVertical = YES;
    self.collectionView.allowsMultipleSelectionDuringEditing = YES;
    [self.collectionView registerClass:AZAVaultCell.class forCellWithReuseIdentifier:@"c"];
    _empty = [UILabel new];
    _empty.numberOfLines = 0;
    _empty.textAlignment = NSTextAlignmentCenter;
    _empty.font = [UIFont systemFontOfSize:15];
    _empty.textColor = UIColor.secondaryLabelColor;
    _empty.text = _none ?: T(@"Todavía no hay nada.\n\nPrende \"Descargar estados\" y, al ver un estado, toca la flecha. Aparece aquí.",
                    @"Nothing here yet.\n\nTurn on \"Download status\" and tap the arrow while viewing a status. It shows up here.");
    self.collectionView.backgroundView = _empty;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(load) name:kVaultChanged object:nil];
    [self load];
}
- (void)viewWillDisappear:(BOOL)a {
    [super viewWillDisappear:a];
    if (self.isMovingFromParentViewController) [self.navigationController setToolbarHidden:YES animated:a];
}
- (void)load {
    NSString *dir = [AZAVault folder:_folder ?: kStatusFolder];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        if ([f hasPrefix:@"."]) continue;
        AZAVaultItem *i = [AZAVaultItem new];
        i.path = [dir stringByAppendingPathComponent:f];
        i.date = [[NSFileManager.defaultManager attributesOfItemAtPath:i.path error:nil] fileModificationDate] ?: NSDate.distantPast;
        [out addObject:i];
    }
    [out sortUsingComparator:^NSComparisonResult(AZAVaultItem *a, AZAVaultItem *b) { return [b.date compare:a.date]; }];
    _items = out;
    _empty.hidden = out.count > 0;
    [self.collectionView reloadData];
    [self bars];
}
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    _empty.frame = CGRectInset(self.collectionView.bounds, 40, 0);
}

// ---- Barra: Seleccionar / compartir / borrar ----
- (void)bars {
    BOOL ed = self.collectionView.isEditing;
    if (!_items.count && ed) { self.collectionView.editing = ed = NO; }
    self.navigationItem.rightBarButtonItem = !_items.count ? nil : [[UIBarButtonItem alloc]
        initWithTitle:ed ? T(@"Listo", @"Done") : T(@"Seleccionar", @"Select") style:UIBarButtonItemStylePlain target:self action:@selector(flip)];
    NSUInteger n = self.collectionView.indexPathsForSelectedItems.count;
    UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(shareSome:)];
    UIBarButtonItem *del = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash target:self action:@selector(deleteSome)];
    share.enabled = del.enabled = n > 0;
    UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbarItems = @[share, gap, del];
    if (self.navigationController.isToolbarHidden == ed) [self.navigationController setToolbarHidden:!ed animated:YES];
}
- (void)flip {
    BOOL ed = !self.collectionView.isEditing;
    self.collectionView.editing = ed;
    if (!ed) for (NSIndexPath *p in self.collectionView.indexPathsForSelectedItems) [self.collectionView deselectItemAtIndexPath:p animated:NO];
    [self bars];
}
- (NSArray<AZAVaultItem *> *)picked {
    NSMutableArray *a = [NSMutableArray array];
    for (NSIndexPath *p in self.collectionView.indexPathsForSelectedItems) if (p.item < (NSInteger)_items.count) [a addObject:_items[p.item]];
    return a;
}
- (void)share:(NSArray<AZAVaultItem *> *)what from:(id)source {
    if (!what.count) return;
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:[what valueForKey:@"previewItemURL"] applicationActivities:nil];
    if ([source isKindOfClass:UIBarButtonItem.class]) a.popoverPresentationController.barButtonItem = source;
    else { a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), 80, 1, 1); }
    [self presentViewController:a animated:YES completion:nil];
}
- (void)shareSome:(id)b { [self share:[self picked] from:b]; }
- (void)deleteSome { [self remove:[self picked]]; }
- (void)remove:(NSArray<AZAVaultItem *> *)what {
    if (!what.count) return;
    NSString *q = what.count == 1 ? T(@"¿Borrar este estado guardado?", @"Delete this saved status?")
                                  : [NSString stringWithFormat:T(@"¿Borrar %lu estados guardados?", @"Delete %lu saved statuses?"), (unsigned long)what.count];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:q message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Cancelar", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:T(@"Borrar", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        for (AZAVaultItem *i in what) [NSFileManager.defaultManager removeItemAtPath:i.path error:nil];
        self.collectionView.editing = NO;
        [self load];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)toPhotos:(AZAVaultItem *)i {
    if (!AZAIsVideo(i.path)) {
        UIImage *img = [UIImage imageWithContentsOfFile:i.path];
        if (img) UIImageWriteToSavedPhotosAlbum(img, self, @selector(image:done:info:), NULL);
    } else if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(i.path)) {
        UISaveVideoAtPathToSavedPhotosAlbum(i.path, self, @selector(image:done:info:), NULL);
    }
}
- (void)image:(id)thing done:(NSError *)e info:(void *)info {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:e ? T(@"No se pudo guardar en Fotos", @"Couldn't save to Photos") : T(@"Guardado en Fotos", @"Saved to Photos")
                                                               message:e.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// ---- Cuadrícula ----
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return _items.count; }
- (CGSize)collectionView:(UICollectionView *)c layout:(UICollectionViewLayout *)l sizeForItemAtIndexPath:(NSIndexPath *)ip {
    CGFloat room = c.bounds.size.width - 32 - c.safeAreaInsets.left - c.safeAreaInsets.right;
    NSInteger n = MAX(3, (NSInteger)(room / 150));
    CGFloat w = floor((room - 8 * (n - 1)) / n);
    return CGSizeMake(MAX(w, 40), round(MAX(w, 40) * 1.55));
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)ip {
    AZAVaultCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:ip];
    NSString *path = _items[ip.item].path;
    cell.path = path;
    cell.play.hidden = !AZAIsVideo(path);
    cell.when.hidden = !_folder;
    if (_folder) cell.when.text = [NSDateFormatter localizedStringFromDate:_items[ip.item].date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    cell.photo.image = [_thumbs objectForKey:path];
    if (!cell.photo.image) {
        NSCache *cache = _thumbs;
        dispatch_async(_work, ^{
            UIImage *t = [AZAStatusVaultController thumb:path];
            if (!t) return;
            [cache setObject:t forKey:path];
            dispatch_async(dispatch_get_main_queue(), ^{ if ([cell.path isEqualToString:path]) cell.photo.image = t; });
        });
    }
    return cell;
}
+ (UIImage *)thumb:(NSString *)path {
    NSURL *u = [NSURL fileURLWithPath:path];
    CGImageRef cg = NULL;
    if (AZAIsVideo(path)) {
        AVAssetImageGenerator *g = [[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset assetWithURL:u]];
        g.appliesPreferredTrackTransform = YES;
        g.maximumSize = CGSizeMake(600, 600);
        cg = [g copyCGImageAtTime:CMTimeMakeWithSeconds(0.2, 600) actualTime:NULL error:NULL];
    } else {
        CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)u, NULL);
        if (s) {
            cg = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{
                (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                (id)kCGImageSourceThumbnailMaxPixelSize: @600 });
            CFRelease(s);
        }
    }
    UIImage *i = cg ? [UIImage imageWithCGImage:cg] : nil;
    if (cg) CGImageRelease(cg);
    return i;
}
- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)ip {
    if (c.isEditing) { [self bars]; return; }
    [c deselectItemAtIndexPath:ip animated:YES];
    QLPreviewController *q = [QLPreviewController new];
    q.dataSource = self;
    q.currentPreviewItemIndex = ip.item;
    [self presentViewController:q animated:YES completion:nil];
}
- (void)collectionView:(UICollectionView *)c didDeselectItemAtIndexPath:(NSIndexPath *)ip { if (c.isEditing) [self bars]; }
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)q { return _items.count; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)q previewItemAtIndex:(NSInteger)i { return _items[i]; }

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)c contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)ip point:(CGPoint)p {
    if (c.isEditing || ip.item >= (NSInteger)_items.count) return nil;
    AZAVaultItem *i = _items[ip.item];
    __weak AZAStatusVaultController *me = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *s) {
        UIAction *photos = [UIAction actionWithTitle:T(@"Pasar a Fotos", @"Save to Photos") image:[UIImage systemImageNamed:@"photo.on.rectangle"] identifier:nil
                                             handler:^(UIAction *a) { [me toPhotos:i]; }];
        UIAction *share = [UIAction actionWithTitle:T(@"Compartir", @"Share") image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil
                                            handler:^(UIAction *a) { [me share:@[i] from:nil]; }];
        UIAction *del = [UIAction actionWithTitle:T(@"Borrar", @"Delete") image:[UIImage systemImageNamed:@"trash"] identifier:nil
                                          handler:^(UIAction *a) { [me remove:@[i]]; }];
        del.attributes = UIMenuElementAttributesDestructive;
        return [UIMenu menuWithTitle:@"" children:@[photos, share, del]];
    }];
}
@end
