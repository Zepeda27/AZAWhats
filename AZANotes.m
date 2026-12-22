#import "AZANotes.h"
#import "AZATheme.h"

NSString *const kAZANotesChanged = @"AZANotesChanged";
static NSString *const kNotes = @"aza_notes";
static NSString *const kQuick = @"aza_quick_replies";
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

#pragma mark - Editor de texto compartido

@interface AZATextEditor : UIViewController
@property (nonatomic, copy) NSString *text, *hint, *keyValue, *keyHint;
@property (nonatomic) BOOL hasKey;                       // muestra también el campo "/palabra"
@property (nonatomic, copy) BOOL (^onSave)(NSString *key, NSString *text);   // NO = no cerrar
@property (nonatomic, copy) void (^onDelete)(void);
@end
@implementation AZATextEditor { UITextView *_tv; UITextField *_tf; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [AZATheme background];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];

    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:st];

    if (self.hasKey) {
        _tf = [UITextField new];
        _tf.text = self.keyValue;
        _tf.placeholder = self.keyHint;
        _tf.font = [UIFont systemFontOfSize:17];
        _tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _tf.autocorrectionType = UITextAutocorrectionTypeNo;
        _tf.backgroundColor = [AZATheme card];
        _tf.layer.cornerRadius = 14;
        UILabel *slash = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 28, 48)];
        slash.text = @"/"; slash.textAlignment = NSTextAlignmentRight;
        slash.textColor = [UIColor secondaryLabelColor];
        _tf.leftView = slash; _tf.leftViewMode = UITextFieldViewModeAlways;
        [_tf.heightAnchor constraintEqualToConstant:48].active = YES;
        [st addArrangedSubview:_tf];
    }
    UILabel *hint = [UILabel new];
    hint.text = self.hint; hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:13]; hint.textColor = [UIColor secondaryLabelColor];
    [st addArrangedSubview:hint];

    _tv = [UITextView new];
    _tv.text = self.text;
    _tv.font = [UIFont systemFontOfSize:17];
    _tv.backgroundColor = [AZATheme card];
    _tv.layer.cornerRadius = 14;
    _tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    [_tv.heightAnchor constraintEqualToConstant:150].active = YES;
    [st addArrangedSubview:_tv];

    if (self.onDelete) {
        UIButton *del = [UIButton buttonWithType:UIButtonTypeSystem];
        [del setTitle:T(@"Borrar", @"Delete") forState:UIControlStateNormal];
        [del setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        del.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
        [del addTarget:self action:@selector(del) forControlEvents:UIControlEventTouchUpInside];
        [del.heightAnchor constraintEqualToConstant:44].active = YES;
        [st addArrangedSubview:del];
    }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [st.topAnchor constraintEqualToAnchor:g.topAnchor constant:16],
        [st.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [st.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
    ]];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; [(_tf && !_tf.text.length) ? _tf : _tv becomeFirstResponder]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)save {
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (!self.onSave || self.onSave([_tf.text stringByTrimmingCharactersInSet:ws], [_tv.text stringByTrimmingCharactersInSet:ws]))
        [self close];
}
- (void)del { self.onDelete(); [self close]; }
+ (void)present:(AZATextEditor *)e from:(UIViewController *)vc {
    [vc presentViewController:[[UINavigationController alloc] initWithRootViewController:e] animated:YES completion:nil];
}
@end

#pragma mark - Pendientes

@implementation AZANotes
+ (NSMutableDictionary *)store {
    static NSMutableDictionary *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kNotes];
        s = d ? [d mutableCopy] : [NSMutableDictionary dictionary];
    });
    return s;
}
+ (NSString *)textFor:(NSString *)jid { return jid ? [self store][jid][@"text"] : nil; }
+ (void)setText:(NSString *)text name:(NSString *)name for:(NSString *)jid {
    if (!jid.length) return;
    [self store][jid] = text.length ? @{ @"text": text, @"name": name ?: @"", @"date": NSDate.date } : nil;
    [[NSUserDefaults standardUserDefaults] setObject:[self store] forKey:kNotes];
    [[NSNotificationCenter defaultCenter] postNotificationName:kAZANotesChanged object:jid];
}
+ (NSArray<NSDictionary *> *)all {
    NSMutableArray *out = [NSMutableArray array];
    [[self store] enumerateKeysAndObjectsUsingBlock:^(NSString *jid, NSDictionary *n, BOOL *stop) {
        NSMutableDictionary *m = [n mutableCopy]; m[@"jid"] = jid; [out addObject:m];
    }];
    [out sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    return out;
}
+ (void)editFrom:(UIViewController *)vc jid:(NSString *)jid name:(NSString *)name {
    if (!jid.length || !vc) return;
    NSString *old = [self textFor:jid];
    AZATextEditor *e = [AZATextEditor new];
    e.title = name.length ? name : T(@"Pendiente", @"To-do");
    e.text = old;
    e.hint = T(@"Solo lo ves tú. Aparece arriba cada vez que abres este chat.",
               @"Only you see it. It shows on top every time you open this chat.");
    e.onSave = ^BOOL(NSString *k, NSString *text) { [AZANotes setText:text name:name for:jid]; return YES; };
    if (old.length) e.onDelete = ^{ [AZANotes setText:nil name:nil for:jid]; };
    [AZATextEditor present:e from:vc];
}
@end

@implementation AZANotesController { NSArray *_items; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Mis pendientes", @"My to-dos");
    [AZATheme styleTable:self.tableView];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(load) name:kAZANotesChanged object:nil];
    [self load];
}
- (void)load { _items = [AZANotes all]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _items.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"Para crear uno, entra a un chat y deja presionado el nombre del contacto.",
             @"To add one, open a chat and long-press the contact name.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card];
    NSString *name = _items[ip.row][@"name"];
    c.textLabel.text = name.length ? name : T(@"Chat", @"Chat");
    c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    c.detailTextLabel.text = _items[ip.row][@"text"];
    c.detailTextLabel.numberOfLines = 3;
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    [AZANotes editFrom:self jid:_items[ip.row][@"jid"] name:_items[ip.row][@"name"]];
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e == UITableViewCellEditingStyleDelete) [AZANotes setText:nil name:nil for:_items[ip.row][@"jid"]];
}
@end

#pragma mark - Respuestas rápidas

@implementation AZAQuick
+ (NSArray<NSDictionary *> *)all { return [[NSUserDefaults standardUserDefaults] arrayForKey:kQuick] ?: @[]; }
+ (void)save:(NSArray<NSDictionary *> *)items { [[NSUserDefaults standardUserDefaults] setObject:items forKey:kQuick]; }
+ (BOOL)key:(NSString *)a is:(NSString *)b {
    return [a compare:b options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] == NSOrderedSame;
}
+ (NSString *)textForKey:(NSString *)key {
    for (NSDictionary *q in [self all]) if ([self key:q[@"key"] is:key]) return q[@"text"];
    return nil;
}
@end

@implementation AZAQuickController { NSMutableArray<NSDictionary *> *_items; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Respuestas rápidas", @"Quick replies");
    [AZATheme styleTable:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    _items = [[AZAQuick all] mutableCopy];
}
- (void)add { [self edit:-1]; }
- (void)edit:(NSInteger)i {
    AZATextEditor *e = [AZATextEditor new];
    e.hasKey = YES;
    e.title = i < 0 ? T(@"Nueva respuesta", @"New reply") : T(@"Editar respuesta", @"Edit reply");
    e.keyHint = T(@"precios", @"prices");
    e.hint = T(@"En el chat escribe la barra, la palabra y un espacio: se cambia por este mensaje.",
               @"In a chat type the slash, the word and a space: it becomes this message.");
    if (i >= 0) { e.keyValue = _items[i][@"key"]; e.text = _items[i][@"text"]; }
    __weak typeof(self) me = self;
    __weak AZATextEditor *we = e;
    e.onSave = ^BOOL(NSString *key, NSString *text) {
        while ([key hasPrefix:@"/"]) key = [key substringFromIndex:1];
        NSString *error = nil;
        NSCharacterSet *bad = NSCharacterSet.alphanumericCharacterSet.invertedSet;
        if (!key.length || !text.length) error = T(@"Escribe la palabra y el mensaje.", @"Write the word and the message.");
        else if ([key rangeOfCharacterFromSet:bad].location != NSNotFound)
            error = T(@"La palabra solo puede llevar letras y números, sin espacios.", @"The word can only have letters and numbers, no spaces.");
        else for (NSInteger k = 0; k < (NSInteger)[AZAQuick all].count; k++)
            if (k != i && [AZAQuick key:[AZAQuick all][k][@"key"] is:key]) error = T(@"Ya tienes otra con esa palabra.", @"You already have one with that word.");
        if (error) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:error message:nil preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [we presentViewController:a animated:YES completion:nil];
            return NO;
        }
        [me put:@{ @"key": key, @"text": text } at:i];
        return YES;
    };
    if (i >= 0) e.onDelete = ^{ [me put:nil at:i]; };
    [AZATextEditor present:e from:self];
}
- (void)put:(NSDictionary *)q at:(NSInteger)i {
    if (i < 0) [_items addObject:q]; else if (q) _items[i] = q; else [_items removeObjectAtIndex:i];
    [AZAQuick save:_items];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _items.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return T(@"Toca + para agregar. En cualquier chat escribe /palabra y un espacio.",
             @"Tap + to add one. In any chat type /word and a space.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = [AZATheme card];
    c.textLabel.text = [@"/" stringByAppendingString:_items[ip.row][@"key"]];
    c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    c.detailTextLabel.text = _items[ip.row][@"text"];
    c.detailTextLabel.numberOfLines = 2;
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES]; [self edit:ip.row];
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e == UITableViewCellEditingStyleDelete) [self put:nil at:ip.row];
}
@end
