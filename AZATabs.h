#import <UIKit/UIKit.h>

// Personalizar barra inferior: orden de los iconos, cuáles salen y accesos directos.
@interface AZATabsController : UIViewController
@end

#ifdef __cplusplus
extern "C" {
#endif
BOOL AZATabsHas(NSString *shortcut);                     // ¿ese acceso directo está puesto en la barra?
void AZATabsBadge(NSString *shortcut, NSInteger n);      // numerito sobre su icono; 0 lo quita
#ifdef __cplusplus
}
#endif
