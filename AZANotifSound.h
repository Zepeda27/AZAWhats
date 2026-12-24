#import <UIKit/UIKit.h>

// Pantalla "Tono de notificación": elige/importa un tono y lo comparte con la
// extensión de notificaciones (ServiceExtension) por el App Group del perfil.
@interface AZANotifSoundController : UITableViewController
@end

// id del App Group del perfil (el primero), o nil si el perfil no trae ninguno
NSString *AZANotifGroupId(void);
