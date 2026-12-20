#import "AZALog.h"

// =====================================================================
// AZAWhats — Registro de diagnóstico
// Escribe líneas con hora a <Documents>/AZAWhats.log. Pantalla para
// verlo, compartirlo (enviármelo) y borrarlo.
// =====================================================================

NSString *AZALogPath(void) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [dir stringByAppendingPathComponent:@"AZAWhats.log"];
}

void AZALog(NSString *fmt, ...) {
    if (!fmt) return;
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    static NSDateFormatter *df = nil;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm:ss"; }
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [df stringFromDate:[NSDate date]], msg];

    @synchronized ([AZALogController class]) {
        NSString *path = AZALogPath();
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        unsigned long long size = [fh seekToEndOfFile];
        if (size > 250000) {   // si crece mucho, reiniciar
            [fh closeFile];
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

@implementation AZALogController {
    UITextView *_tv;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Registro AZA";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.editable = NO;
    _tv.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont systemFontOfSize:12];
    [self.view addSubview:_tv];

    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                      target:self action:@selector(shareLog)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash
                                                      target:self action:@selector(clearLog)]
    ];
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(closeLog)];
}

- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }

- (void)reload {
    NSString *t = [NSString stringWithContentsOfFile:AZALogPath() encoding:NSUTF8StringEncoding error:nil];
    _tv.text = t.length ? t : @"(registro vacío — usá una función y volvé a entrar)";
    if (_tv.text.length) [_tv scrollRangeToVisible:NSMakeRange(_tv.text.length - 1, 1)];
}

- (void)shareLog {
    NSURL *u = [NSURL fileURLWithPath:AZALogPath()];
    NSArray *items = [[NSFileManager defaultManager] fileExistsAtPath:AZALogPath()] ? @[u] : @[_tv.text ?: @""];
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width - 40, 40, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

- (void)clearLog {
    [[NSFileManager defaultManager] removeItemAtPath:AZALogPath() error:nil];
    [self reload];
}

- (void)closeLog { [self dismissViewControllerAnimated:YES completion:nil]; }

@end
