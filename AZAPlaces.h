#import <UIKit/UIKit.h>

// Ubicación falsa fija, ruta falsa, lugares guardados y ubicaciones de los chats
#ifdef __cplusplus
extern "C" {
#endif
NSString *AZAFakeState(NSString *key);                   // renglón de abajo en el menú: el lugar o la ruta puesta
BOOL AZAFakeReady(NSString *key);                        // ¿ya hay lugar (fake_location) o ruta (fake_route)?
void AZAFakeRestart(void);                               // la ruta empieza de nuevo desde el principio
UIViewController *AZAFakePlaceScreen(void);              // elegir el lugar y prenderla
#ifdef __cplusplus
}
#endif
@interface AZARouteController : UITableViewController
@end
@interface AZASavedPlacesController : UITableViewController
@end
@interface AZAPlaceHistoryController : UITableViewController
@end
