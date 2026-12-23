#import <UIKit/UIKit.h>

// Modo invitado: se presta el teléfono con un solo chat abierto; para salir de él hace falta Face ID
#ifdef __cplusplus
extern "C" {
#endif
BOOL AZAGuestOn(void);                                   // ¿hay alguien prestado ahora?
void AZAGuestStart(NSString *jid, NSString *other);      // abre ese chat y se queda en él
void AZAGuestOwner(void);                                // el dueño ya pasó el bloqueo al abrir WhatsApp
UIViewController *AZAChatOnScreen(NSString **jid);       // el chat que se está viendo, o nil
#ifdef __cplusplus
}
#endif
