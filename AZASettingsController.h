#import <UIKit/UIKit.h>

// Pantalla de ajustes de AZAWhats (el menú con secciones e interruptores).
// Es autocontenida: guarda todo en NSUserDefaults y respeta la licencia.
@interface AZASettingsController : UITableViewController
+ (NSArray<NSString *> *)toggleKeys;      // todos los interruptores del menú, para exportar e importar
@end
