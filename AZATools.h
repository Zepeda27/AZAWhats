#import <UIKit/UIKit.h>

// Centro de avisos: novedades de cada versión, leídas de los releases del repo.
@interface AZANewsController : UITableViewController
@end

// Respaldo de los ajustes de AZAWhats (no de los chats).
@interface AZASettingsBackup : NSObject
+ (NSURL *)writeFileWithToggles:(NSArray<NSString *> *)keys;             // nil si falla
+ (NSInteger)applyFile:(NSURL *)url toggles:(NSArray<NSString *> *)keys; // -1 = archivo no válido
@end
