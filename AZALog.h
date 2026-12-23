#import <UIKit/UIKit.h>

// Registro de diagnóstico: escribe líneas a un archivo que podés compartir.
#ifdef __cplusplus
extern "C" {
#endif
void AZALog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *AZALogPath(void);
// Qué se está haciendo: si WhatsApp se cierra ahí, se anota al volver a abrir. NULL = nada delicado.
void AZAStep(const char *what);
#ifdef __cplusplus
}
#endif

// Pantalla para ver / compartir / borrar el registro.
@interface AZALogController : UIViewController
@end
