#import <UIKit/UIKit.h>

// Registro de diagnóstico: escribe líneas a un archivo que podés compartir.
#ifdef __cplusplus
extern "C" {
#endif
void AZALog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *AZALogPath(void);
#ifdef __cplusplus
}
#endif

// Pantalla para ver / compartir / borrar el registro.
@interface AZALogController : UIViewController
@end
