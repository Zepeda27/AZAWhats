#import <UIKit/UIKit.h>

// Almacenamiento: cuánto ocupa WhatsApp, qué se puede limpiar y la limpieza automática.
@interface AZAStorageController : UIViewController
@end

#ifdef __cplusplus
extern "C" {
#endif
void AZAStorageAutoClean(void);     // al abrir WhatsApp, fuera del hilo principal
unsigned long long AZAFolderSize(NSString *dir);   // lo que ocupa una carpeta (tarda: fuera del hilo principal)
#ifdef __cplusplus
}
#endif
