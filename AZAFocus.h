#import <UIKit/UIKit.h>

// Modo concentración: cuando está activo, solo pasan las notificaciones de las
// personas elegidas; el resto se silencia. Se activa a mano o por programación
// (días de la semana + rango de hora).
BOOL AZAFocusActiveNow(void);
BOOL AZAFocusShouldSuppress(NSString *threadId, NSString *title);   // YES => ocultar el aviso
BOOL AZAFocusAllowed(NSString *jid);
void AZAFocusSetAllowed(NSString *jid, NSString *name, BOOL allowed);

@interface AZAFocusController : UITableViewController
@end
