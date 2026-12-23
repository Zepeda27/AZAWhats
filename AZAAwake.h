#import <UIKit/UIKit.h>

// Revisar mensajes con WhatsApp cerrado (background_mode), al moverse (wake_move) y el registro de qué lo despierta
@interface AZAWakesController : UITableViewController
@end
#ifdef __cplusplus
extern "C" {
#endif
NSString *AZAAwakeText(void);        // cuántas veces lo despertaron hoy; nil si no hay nada que contar
void AZAMoveAsk(void (^done)(BOOL ok));                  // permiso de ubicación "Siempre"
#ifdef __cplusplus
}
#endif
