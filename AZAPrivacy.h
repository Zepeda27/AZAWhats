#import <UIKit/UIKit.h>

// Privacidad que depende de con quién hablas (excepciones) o de la hora (disponibilidad programada)
#ifdef __cplusplus
extern "C" {
#endif
// ¿Se oculta esto con esta persona? `who` = JID, chat o mensaje. Cuenta la excepción, el horario y el menú.
BOOL AZAHideFor(NSString *key, id who);
NSString *AZAScheduleText(void);              // "10:00 p. m. – 7:00 a. m."; nil si está apagada
NSInteger AZAExceptionCount(void);
void AZAPresenceRefresh(void);                // WAHooks.xm: poner al día el "en línea" sin reabrir WhatsApp
#ifdef __cplusplus
}
#endif

@interface AZAExceptionsController : UIViewController
@end
@interface AZAScheduleController : UIViewController
@end
