#import "AZAFiles.h"
#import "AZABackup.h"
#import "AZAChats.h"
#import "AZACards.h"
#import "AZADB.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <ImageIO/ImageIO.h>
#import <AVFoundation/AVFoundation.h>
#import <QuickLook/QuickLook.h>

// =====================================================================
// AZAWhats — Visor de archivos (file_viewer)
// Lista los archivos de tus chats que ya están en el iPhone, los abre y los comparte.
// No los borra ni los mueve: WhatsApp lleva la cuenta de ellos. No salen los de chats
// bloqueados ni los de "ver una vez".
// =====================================================================

static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

@interface AZAFile : NSObject <QLPreviewItem>
@property (nonatomic, copy) NSString *path, *name, *chat;
@property (nonatomic) double date;
@property (nonatomic) long long size;
@property (nonatomic) BOOL mine;
@property (nonatomic, strong) NSURL *shown;                    // copia con su nombre de verdad
@end
@implementation AZAFile
- (NSURL *)previewItemURL { return self.shown ?: [NSURL fileURLWithPath:self.path]; }
- (NSString *)previewItemTitle { return self.name; }
@end

typedef NS_ENUM(NSInteger, AZAKind) { AZAKindDocs, AZAKindPhotos, AZAKindVideos, AZAKindAudios };

#pragma mark - Buscar (fuera del hilo principal)

static NSArray<NSString *> *AZABases(void) {                    // WhatsApp guarda rutas a medias
    id m = [AZABackup manager];
    NSMutableArray *b = [NSMutableArray array];
    for (NSString *k in @[@"containerURL", @"userContainerURL"]) {
        NSURL *u = [m respondsToSelector:NSSelectorFromString(k)] ? [m valueForKey:k] : nil;
        if ([u isKindOfClass:NSURL.class]) { [b addObject:[u.path stringByAppendingPathComponent:@"Message"]]; [b addObject:u.path]; }
    }
    return b;
}
static NSArray<AZAFile *> *AZAFind(AZAKind kind, NSArray<AZAChat *> *chats) {
    NSMutableDictionary<NSNumber *, NSString *> *names = [NSMutableDictionary dictionary];
    for (AZAChat *c in chats) if (c.pk > 0) names[@(c.pk)] = c.name;
    sqlite3 *db = names.count ? AZADBOpen() : NULL;
    if (!db) return nil;
    NSMutableArray *out = nil;
    if (AZAColumns(db, @"ZWAMEDIAITEM", @[@"ZMESSAGE", @"ZMEDIALOCALPATH", @"ZTITLE", @"ZFILESIZE"]) && AZAColumns(db, @"ZWAMESSAGE", @[@"ZCHATSESSION", @"ZISFROMME", @"ZMESSAGETYPE", @"ZMESSAGEDATE", @"ZTEXT"])) {
        out = [NSMutableArray array];
        NSArray *bases = AZABases();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *types = @[@"8", @"1", @"2, 11", @"3"][kind];
        AZARows(db, [NSString stringWithFormat:@"SELECT i.ZMEDIALOCALPATH, i.ZTITLE, m.ZTEXT, i.ZFILESIZE, m.ZMESSAGEDATE, m.ZISFROMME, m.ZCHATSESSION FROM ZWAMESSAGE m JOIN ZWAMEDIAITEM i ON i.ZMESSAGE = m.Z_PK "
                     "WHERE m.ZMESSAGETYPE IN (%@) AND i.ZMEDIALOCALPATH IS NOT NULL AND m.ZCHATSESSION IN (%@) ORDER BY m.ZMESSAGEDATE DESC LIMIT 3000", types, [names.allKeys componentsJoinedByString:@","]], ^(sqlite3_stmt *s) {
            NSString *rel = AZAText8(s, 0), *full = nil;
            if (!rel) return;
            for (NSString *b in bases) { NSString *p = [b stringByAppendingPathComponent:rel]; if ([fm fileExistsAtPath:p]) { full = p; break; } }
            if (!full) return;                                 // todavía no se descarga, o ya se borró
            AZAFile *f = [AZAFile new];
            f.path = full;
            NSString *ext = rel.pathExtension, *title = kind == AZAKindDocs ? AZAText8(s, 1) ?: AZAText8(s, 2) : nil;
            if (title.length) f.name = !ext.length || [title.pathExtension.lowercaseString isEqual:ext.lowercaseString] ? title : [title stringByAppendingPathExtension:ext];
            else f.name = @[rel.lastPathComponent, T(@"Foto", @"Photo"), T(@"Video", @"Video"), T(@"Audio", @"Audio")][kind];
            f.size = sqlite3_column_int64(s, 3) ?: (long long)[[fm attributesOfItemAtPath:full error:nil] fileSize];
            f.date = sqlite3_column_double(s, 4);
            f.mine = sqlite3_column_int(s, 5) != 0;
            f.chat = names[@(sqlite3_column_int64(s, 6))] ?: @"";
            [out addObject:f];
        });
    }
    sqlite3_close(db);
    return out;
}

static NSCache<NSString *, UIImage *> *gThumbs;
static UIImage *AZAThumb(NSString *path, BOOL video) {
    if (video) {
        AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]]];
        g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(160, 160);
        CGImageRef i = [g copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
        UIImage *u = i ? [UIImage imageWithCGImage:i] : nil;
        CGImageRelease(i);
        return u;
    }
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!s) return nil;
    CGImageRef i = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @160 });
    CFRelease(s);
    UIImage *u = i ? [UIImage imageWithCGImage:i] : nil;
    CGImageRelease(i);
    return u;
}

#pragma mark - Pantalla

@interface AZAFilesController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, QLPreviewControllerDataSource>
@end
@implementation AZAFilesController {
    UITableView *_table;
    NSArray<AZAChat *> *_chats;
    NSMutableDictionary<NSNumber *, NSArray<AZAFile *> *> *_all;
    NSArray<AZAFile *> *_shown;
    AZAKind _kind;
    BOOL _bySize, _failed;
    NSString *_query;
    dispatch_queue_t _work;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Archivos", @"Files");
    if (!gThumbs) { gThumbs = [NSCache new]; gThumbs.countLimit = 300; }
    _work = dispatch_queue_create("aza.files", DISPATCH_QUEUE_SERIAL);
    _all = [NSMutableDictionary dictionary];
    _chats = AZAChatList();
    _table = AZACardTable(self, 20);
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UISearchController *s = [[UISearchController alloc] initWithSearchResultsController:nil];
    s.searchResultsUpdater = self; s.obscuresBackgroundDuringPresentation = NO;
    s.searchBar.placeholder = T(@"Buscar por nombre o chat", @"Search by name or chat");
    self.navigationItem.searchController = s;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    [self sortButton];
    [self load];
}
- (void)sortButton {
    __weak AZAFilesController *me = self;
    UIAction *(^act)(NSString *, NSString *, BOOL) = ^UIAction *(NSString *t, NSString *icon, BOOL size) {
        UIAction *a = [UIAction actionWithTitle:t image:[UIImage systemImageNamed:icon] identifier:nil handler:^(UIAction *x) { [me sort:size]; }];
        a.state = size == self->_bySize ? UIMenuElementStateOn : UIMenuElementStateOff;
        return a;
    };
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"] menu:
        [UIMenu menuWithTitle:T(@"Ordenar", @"Sort") children:@[act(T(@"Más recientes", @"Newest"), @"clock", NO), act(T(@"Más pesados", @"Largest"), @"internaldrive", YES)]]];
}
- (void)sort:(BOOL)size { _bySize = size; [self sortButton]; [self filter]; }
- (void)load {
    AZAKind k = _kind;
    if (_all[@(k)]) { [self filter]; return; }
    _shown = nil; _failed = NO;
    [_table reloadData];
    NSArray *chats = _chats;
    dispatch_async(_work, ^{
        NSArray *a = AZAFind(k, chats);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (a) self->_all[@(k)] = a;
            if (self->_kind != k) return;
            self->_failed = !a;
            [self filter];
        });
    });
}
- (void)filter {
    NSArray *a = _all[@(_kind)];
    if (_query.length) a = [a filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR chat CONTAINS[cd] %@", _query, _query]];
    if (_bySize) a = [a sortedArrayUsingComparator:^NSComparisonResult(AZAFile *x, AZAFile *y) { return x.size < y.size ? NSOrderedDescending : x.size > y.size ? NSOrderedAscending : NSOrderedSame; }];
    _shown = a;
    [_table reloadData];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)s {
    NSString *q = [s.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([q isEqual:_query ?: @""]) return;
    _query = q;
    if (_all[@(_kind)]) [self filter];
}
- (void)kind:(UISegmentedControl *)s { _kind = s.selectedSegmentIndex; [self load]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _shown.count ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s ? _shown.count : 1; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return s ? 14 : 8; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s { return 0.01; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return [UIView new]; }
- (UIView *)tableView:(UITableView *)t viewForFooterInSection:(NSInteger)s { return [UIView new]; }
- (NSString *)size:(long long)b { return [NSByteCountFormatter stringFromByteCount:b countStyle:NSByteCountFormatterCountStyleFile]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!ip.section) {
        UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:@[T(@"Documentos", @"Docs"), T(@"Fotos", @"Photos"), T(@"Videos", @"Videos"), T(@"Audios", @"Audio")]];
        s.selectedSegmentIndex = _kind;
        s.apportionsSegmentWidthsByContent = YES;
        [s addTarget:self action:@selector(kind:) forControlEvents:UIControlEventValueChanged];
        long long sum = 0;
        for (AZAFile *f in _shown) sum += f.size;
        NSString *say = _failed ? T(@"No se pudieron leer los archivos. Mándame el informe desde AZA › Registro.", @"Couldn't read the files. Send the log from AZA › Diagnostics.")
            : !_shown ? T(@"Buscando…", @"Searching…") : !_shown.count ? (_query.length ? T(@"Sin resultados.", @"No results.") : T(@"No hay ninguno en este iPhone.", @"None on this iPhone."))
            : [NSString stringWithFormat:T(@"%lu en este iPhone · %@", @"%lu on this iPhone · %@"), (unsigned long)_shown.count, [self size:sum]];
        return AZACard(AZAStack(UILayoutConstraintAxisVertical, 10, @[s, AZAText(say, 13, UIFontWeightRegular, UIColor.secondaryLabelColor)]), 14);
    }
    AZAFile *f = _shown[ip.row];
    UIImageView *pic = [UIImageView new];
    pic.tintColor = [AZATheme accent]; pic.contentMode = UIViewContentModeCenter;
    pic.backgroundColor = [AZATheme separator]; pic.layer.cornerRadius = 10; pic.clipsToBounds = YES;
    [NSLayoutConstraint activateConstraints:@[[pic.widthAnchor constraintEqualToConstant:46], [pic.heightAnchor constraintEqualToConstant:46]]];
    if (_kind == AZAKindDocs) {
        UILabel *e = AZAText(f.path.pathExtension.uppercaseString ?: @"", 12, UIFontWeightHeavy, [AZATheme accent]);
        e.textAlignment = NSTextAlignmentCenter; e.adjustsFontSizeToFitWidth = YES; e.numberOfLines = 1;
        e.frame = CGRectMake(3, 0, 40, 46);
        [pic addSubview:e];
    } else if (_kind == AZAKindAudios) pic.image = [UIImage systemImageNamed:@"waveform"];
    else {
        UIImage *have = [gThumbs objectForKey:f.path];
        if (have) { pic.image = have; pic.contentMode = UIViewContentModeScaleAspectFill; }
        else {
            pic.image = [UIImage systemImageNamed:_kind == AZAKindVideos ? @"video" : @"photo"];
            BOOL video = _kind == AZAKindVideos;
            NSString *p = f.path;
            __weak UIImageView *w = pic;
            dispatch_async(_work, ^{
                if (!w) return;                                // ya pasó de largo
                UIImage *i = AZAThumb(p, video);
                if (!i) return;
                [gThumbs setObject:i forKey:p];
                dispatch_async(dispatch_get_main_queue(), ^{ w.image = i; w.contentMode = UIViewContentModeScaleAspectFill; });
            });
        }
    }
    NSString *when = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:f.date] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterNoStyle];
    UILabel *name = AZAText(_kind == AZAKindDocs ? f.name : f.chat, 15, UIFontWeightSemibold, UIColor.labelColor);
    name.numberOfLines = _kind == AZAKindDocs ? 2 : 1; name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSString *who = f.mine ? T(@"Enviado", @"Sent") : T(@"Recibido", @"Received");
    UILabel *info = AZAText(_kind == AZAKindDocs ? [NSString stringWithFormat:@"%@ · %@", f.chat, when] : [NSString stringWithFormat:@"%@ · %@", who, when], 12, UIFontWeightRegular, UIColor.secondaryLabelColor);
    info.numberOfLines = 1;
    UILabel *size = AZAText([self size:f.size], 13, UIFontWeightRegular, UIColor.secondaryLabelColor); AZAKeep(size);
    UITableViewCell *c = AZACard(AZAStack(UILayoutConstraintAxisHorizontal, 12, @[pic, AZAStack(UILayoutConstraintAxisVertical, 2, @[name, info]), size]), 8);
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}

#pragma mark Abrir

// En disco el archivo tiene un nombre raro; se abre un enlace con su nombre para que así se comparta
- (void)nameIt:(AZAFile *)f {
    if (f.shown && [NSFileManager.defaultManager fileExistsAtPath:f.shown.path]) return;
    NSString *dir = [[NSTemporaryDirectory() stringByAppendingPathComponent:@"aza-archivos"] stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *name = [[f.name stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    if (!name.pathExtension.length && f.path.pathExtension.length) name = [name stringByAppendingPathExtension:f.path.pathExtension];
    if (name.length > 120) name = [[name.stringByDeletingPathExtension substringToIndex:100] stringByAppendingPathExtension:name.pathExtension];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *to = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]];
    f.shown = [fm copyItemAtPath:f.path toPath:to.path error:nil] ? to : nil;       // copia: si alguien la edita, la de WhatsApp no cambia
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!ip.section) return;
    [self nameIt:_shown[ip.row]];
    QLPreviewController *q = [QLPreviewController new];
    q.dataSource = self;
    q.currentPreviewItemIndex = ip.row;
    [self presentViewController:q animated:YES completion:nil];
}
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)q { return _shown.count; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)q previewItemAtIndex:(NSInteger)i { AZAFile *f = _shown[i]; [self nameIt:f]; return f; }
- (void)dealloc { [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"aza-archivos"] error:nil]; }
@end
