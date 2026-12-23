#import <UIKit/UIKit.h>

// Avisos propios (notificaciones del teléfono, sin servidor), abrir un chat y el letrerito de arriba
#ifdef __cplusplus
extern "C" {
#endif
// Abre ese chat; con texto, lo deja escrito para que la persona toque enviar. Nunca envía nada solo.
void AZAOpenChat(NSString *jid, NSString *other, NSString *text);
void AZAOpenSession(id session);                                             // el chat que ya se tiene (WAMutableChatSession)
void AZAAskAlerts(void (^done)(BOOL ok));                                   // pide permiso si hace falta; contesta en el hilo principal
void AZARemind(NSString *key, NSString *title, NSString *body, NSDate *when, NSDictionary *info);   // key empieza con "aza."
void AZAUnremind(NSString *key);
void AZAOnAlert(NSString *prefix, void (^tapped)(NSDictionary *info));      // al tocar un aviso cuya llave empieza así
void AZAToast(NSString *icon, NSString *title, NSString *info, void (^tap)(void));
// Con un botón a la derecha y el tiempo que se queda; tap es tocar lo demás
void AZAToastButton(NSString *icon, NSString *title, NSString *info, void (^tap)(void), NSString *button, void (^press)(void), double secs);
NSString *AZASpan(NSTimeInterval seconds);                                  // "5 min", "3 h", "2 días"
#ifdef __cplusplus
}
#endif
