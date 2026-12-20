#import <UIKit/UIKit.h>

// Selector de fuente y de tamaño de letra.
@interface AZAFontPickerController : UITableViewController
@end

@interface AZATextSizeController : UITableViewController
@end

// Mientras el menú de AZA esté abierto, no aplicar fuente/tamaño custom
// (para que el propio menú se vea parejo). Es un contador (soporta anidado).
#ifdef __cplusplus
extern "C" {
#endif
void AZAFontsSetMenuOpen(BOOL open);
#ifdef __cplusplus
}
#endif
